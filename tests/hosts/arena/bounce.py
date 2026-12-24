"""The script of docs/hosts.md, "Writing a host": nodes of its own in the host's scene, which the host
updates every frame (arena.hpp's run_frames; run.py under CPython)."""
from arena import Node, Scene, Vec, show


class Ball(Node):
    def __init__(self, name: str, pos: Vec, vel: Vec) -> None:
        super().__init__(pos.x, pos.y)
        self.name = name
        self.vel = vel

    def update(self, dt: float) -> None:
        self.pos += self.vel * dt
        x, y = self.pos
        if y < 0.0:
            self.pos = Vec(x, -y)
            self.vel = Vec(self.vel.x, -self.vel.y)
            print(self.name, "bounced at", x)


class Fuse(Node):
    """Its update() raises once: the host reports it and goes on with the other nodes."""

    def __init__(self, frames: int) -> None:
        super().__init__(0.0, 4.0)
        self.frames = frames

    def update(self, dt: float) -> None:
        self.frames -= 1
        if self.frames == 0:
            raise RuntimeError("the fuse burnt down")


def main() -> None:
    scene = Scene()
    start = Vec(0.0, 4.0)
    right = Vec(1.0, 0.0)
    scene.place(Ball("red", start, Vec(0.5, -2.0)), Ball("blue", start + 2.0 * right, Vec(0.5, -4.0)))
    scene.place(Fuse(100), Node(0.0, -4.0), layer=1)
    for node in scene:
        if isinstance(node, Ball):
            print(node.name, "at", list(node.pos))   # the script's own object, as it gave it
        else:
            print("on layer", node.layer, node.pos == start)
    print(len(scene), "nodes, the last at", list(scene[-1].pos))
    show(scene)


if __name__ == "__main__":
    main()
