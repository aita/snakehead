# SPDX-License-Identifier: MIT
"""The camera: flown by hand (mouse and keys) or by itself round the scene."""

import math
from typing import Final

from vecmath import Basis, Vec3, looking

NEAR: Final = 0.1
FIELD_OF_VIEW: Final = math.radians(55.0)  # from the bottom of the picture to its top


class Camera:
    def __init__(self) -> None:
        self.eye = Vec3(0.0, 8.0, 40.0)
        self.yaw = 0.0
        self.pitch = 0.0

    def basis(self) -> Basis:
        across = math.cos(self.pitch)
        return looking(
            Vec3(math.sin(self.yaw) * across, math.sin(self.pitch), -math.cos(self.yaw) * across)
        )

    def look_at(self, target: Vec3) -> None:
        d = (target - self.eye).normalized()
        self.yaw = math.atan2(d.x, -d.z)
        self.pitch = math.asin(d.y)

    def turn(self, dx: float, dy: float) -> None:
        self.yaw += dx * 0.0025
        self.pitch = max(-1.5, min(1.5, self.pitch - dy * 0.0025))

    def move(self, right: float, up: float, forward: float) -> None:
        b = self.basis()
        self.eye = self.eye + b.right * right + b.forward * forward + Vec3(0.0, up, 0.0)
        if self.eye.y < 0.5:
            self.eye = Vec3(self.eye.x, 0.5, self.eye.z)

    def fly(self, t: float) -> None:
        """The automatic flight: a slow orbit that comes near and goes away, high and low."""
        turn = 0.55 + t * 0.07
        away = 35.0 + 8.5 * math.sin(t * 0.11 + 0.4)
        height = 9.0 + 5.5 * math.sin(t * 0.083 - 0.5)
        self.eye = Vec3(math.sin(turn) * away, height, math.cos(turn) * away)
        self.look_at(Vec3(0.0, 5.0 + 1.5 * math.sin(t * 0.05), 0.0))
