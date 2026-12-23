# SPDX-License-Identifier: MIT
"""The sky and the light it gives, drawn once for each place of the sun."""

import math
from typing import Final

from _sdl import lib
from gpu import Commands, Gpu, Sampler, Texture
from passes import ScreenPass, screen_pipeline
from vecmath import Vec3

SUNLIGHT: Final = 20.0  # above the air
MIRROR_LEVELS: Final = 6


def sunlight(sun: Vec3) -> Vec3:
    """The sun's colour at the ground: what the air, haze and ozone of shaders/sky.frag leave."""
    ground, top = 6360.0, 6460.0
    b = ground * sun.y
    length = -b + math.sqrt(b * b - ground * ground + top * top)
    air = haze = ozone = 0.0
    steps = 200
    dt = length / steps
    for i in range(steps):
        p = Vec3(0.0, ground, 0.0) + sun * (dt * (i + 0.5))
        h = p.length() - ground
        air += math.exp(-h / 8.0) * dt
        haze += math.exp(-h / 1.2) * dt
        ozone += max(0.0, 1.0 - abs(h - 25.0) / 15.0) * dt
    lost = haze * 5.6e-3
    return Vec3(
        math.exp(-(air * 5.802e-3 + lost + ozone * 0.650e-3)),
        math.exp(-(air * 13.558e-3 + lost + ozone * 1.881e-3)),
        math.exp(-(air * 33.1e-3 + lost + ozone * 0.085e-3)),
    ) * SUNLIGHT  # fmt: skip


class Environment:
    """Cube maps of the sky: as it is, as surfaces of each roughness mirror it (its levels), and
    as matt surfaces receive it; and the table that says how much of it a surface reflects."""

    def __init__(self, gpu: Gpu) -> None:
        half = lib.SDL_GPU_TEXTUREFORMAT_R16G16B16A16_FLOAT
        linear = gpu.sampler(True)
        self.sky = gpu.cube(half, 512, 1)
        self.mirror = gpu.cube(half, 128, MIRROR_LEVELS)
        self.matt = gpu.cube(half, 16, 1)
        self.reflectance = gpu.target(lib.SDL_GPU_TEXTUREFORMAT_R16G16_FLOAT, 64, 64)
        self.passes: list[ScreenPass] = []
        draw_sky = screen_pipeline(gpu, "sky.frag", half, 0)
        draw_mirror = screen_pipeline(gpu, "environment.frag", half, 1)
        draw_matt = screen_pipeline(gpu, "irradiance.frag", half, 1)

        def add(p: ScreenPass, face: int, roughness: float) -> None:
            p.values[0] = float(face)
            p.values[1] = roughness
            p.values[2] = SUNLIGHT
            self.passes.append(p)

        read = [(self.sky, linear)]
        nothing: list[tuple[Texture, Sampler]] = []
        for face in range(6):
            add(ScreenPass(draw_sky, nothing, [], self.sky, face=face), face, 0.0)
        for face in range(6):
            add(ScreenPass(draw_matt, read, [], self.matt, face=face), face, 0.0)
            for level in range(MIRROR_LEVELS):
                p = ScreenPass(draw_mirror, read, [], self.mirror, face=face, level=level)
                add(p, face, level / (MIRROR_LEVELS - 1))
        table = screen_pipeline(gpu, "reflectance.frag", self.reflectance.form, 0)
        add(ScreenPass(table, nothing, [], self.reflectance), 0, 0.0)

    def draw(self, commands: Commands, sun: Vec3) -> None:
        for p in self.passes:
            p.values[4] = sun.x
            p.values[5] = sun.y
            p.values[6] = sun.z
            p.draw(commands)
