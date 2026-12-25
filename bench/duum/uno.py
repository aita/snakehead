# SPDX-License-Identifier: MIT
"""A headless host for duum: a WAD file, a clock and keys that a script drives.

duum's hostapi.py takes a module named `uno` when one has an `App`; this is that module.
"""

import os
from typing import BinaryIO


class App:
    def build(self, cv): pass
    def draw(self, cv): pass
    def tick(self): pass
    def key(self, uni, scan, ctrl): return False
    def opened(self): pass
    def closed(self): pass


_files: list[BinaryIO] = []
clock = 0  # 60 Hz ticks, set by the driver
keys = 0  # the held-key bits, set by the driver
sounds: list[tuple[int, int, int]] = []  # (slot, volume, separation) since the last frame


def step(ticks, held):
    """The next frame: the clock goes on, and these keys are down."""
    global clock, keys
    clock += ticks
    keys = held
    sounds.clear()


def mount(path):
    _files[:] = [open(path, "rb")]


def size(vol, name):
    return os.fstat(_files[0].fileno()).st_size


def read_at(vol, name, off, n):
    f = _files[0]
    f.seek(off)
    return f.read(n)


def ticks():
    return clock


def keys_down():
    return keys


def beep(midi, ticks):
    pass


def quiet():
    pass


def sfx_load(slot, pcm, rate):
    return None


def sfx_play(slot, vol, sep):
    sounds.append((slot, vol, sep))
