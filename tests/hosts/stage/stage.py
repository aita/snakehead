"""The CPython twin of the stage host's API (stage.hpp, stage.pyi)."""
from __future__ import annotations


class Vec:
    def __init__(self, x: float = 0.0, y: float = 0.0) -> None:
        self.x = x
        self.y = y

    def __add__(self, other: Vec) -> Vec:
        return Vec(self.x + other.x, self.y + other.y)

    def __sub__(self, other: Vec) -> Vec:
        return Vec(self.x - other.x, self.y - other.y)

    def __mul__(self, other: float) -> Vec:
        return Vec(self.x * other, self.y * other)

    def __rmul__(self, other: float) -> Vec:
        return self * other

    def __neg__(self) -> Vec:
        return Vec(-self.x, -self.y)

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Vec) and self.x == other.x and self.y == other.y

    def __len__(self) -> int:
        return 2

    def __getitem__(self, index: int) -> float:
        return [self.x, self.y][index]


class Node:
    def __init__(self, x: float = 0.0, y: float = 0.0) -> None:
        self.layer = 0
        self._x = x
        self._y = y

    @property
    def pos(self) -> Vec:
        return Vec(self._x, self._y)

    @pos.setter
    def pos(self, value: Vec) -> None:
        self._x, self._y = value.x, value.y

    def update(self, dt: float) -> None:
        pass


class Scene:
    def __init__(self) -> None:
        self._nodes: list[Node] = []

    def __len__(self) -> int:
        return len(self._nodes)

    def __getitem__(self, index: int) -> Node:
        return self._nodes[index]

    def place(self, *nodes: Node, layer: int = 0) -> None:
        for n in nodes:
            n.layer = layer
            self._nodes.append(n)


_shown: Scene | None = None


def show(scene: Scene) -> None:
    global _shown
    _shown = scene


def run_frames(frames: int) -> None:
    """The host's frame loop, for run.py: no part of the API."""
    if _shown is None:
        return
    for frame in range(frames):
        for i in range(len(_shown)):
            try:
                _shown[i].update(1.0 / 64.0)
            except Exception as e:
                print("node", i, "in frame", frame, type(e).__name__)
