# SPDX-License-Identifier: MIT
# snakehead: mode=python
from .base import Mode
from . import base


def same(m):
    return m is Mode.ON, m is base.Mode.ON


def give():
    return Mode.OFF


def hinted(m: Mode) -> Mode:
    return m.flip()


def table():
    return {Mode.ON: 1, Mode.OFF: 2}


def held(d):
    d["m"] = Mode.ON
    return d


def show(*xs):
    print(" ".join([str(x) for x in xs]))
