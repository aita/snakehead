"""A program that a host drives frame by frame, all of whose data another thread has read: what each frame drops is the
shared heap's, and the host's steps between the frames have to free it (shared_frames_run.cpp; run.py under CPython)."""

from threading import Thread


class Item:
    def __init__(self, n: int) -> None:
        self.n = n
        self.name = f"item {n}"


class World:
    def __init__(self) -> None:
        self.items = [Item(i) for i in range(100)]
        self.frames = 0


seen: list[int] = []


def look(w: World) -> None:
    seen.append(sum(i.n for i in w.items))


def setup() -> World:
    w = World()
    t = Thread(target=look, args=(w,))
    t.start()
    t.join()
    return w


def frame(w: World) -> None:
    for i in range(len(w.items)):
        w.items[i] = Item(w.items[i].n + 1)
    w.frames += 1


def report(w: World) -> str:
    return f"{w.frames} frames, {sum(i.n for i in w.items)}, {w.items[7].name}, {seen}"
