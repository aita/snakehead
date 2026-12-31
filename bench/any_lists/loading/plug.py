# SPDX-License-Identifier: MIT
"""A module that is loaded."""
from typing import Any

TABLE = [i % 97 for i in range(1000)]
WEIGHTS = [i * 0.5 for i in range(1000)]
GRID = [[(i * j) % 9 for j in range(40)] for i in range(25)]
WORDS = ["ab" + str(i % 10) for i in range(1000)]
KEYS = ["k" + str(i) for i in range(1000)]
COUNTS = {"k" + str(i): i for i in range(1000)}


def run_sum():
    t = 0
    for x in TABLE:
        t += x
    return t


def run_sumf():
    t = 0.0
    for x in WEIGHTS:
        t += x
    return t


def run_poly():
    t = 0
    for x in TABLE:
        t += (x * x + 3 * x) % 7
    return t


def run_dot():
    t = 0.0
    for i in range(len(WEIGHTS)):
        t += WEIGHTS[i] * WEIGHTS[i]
    return t


def run_store():
    for i in range(len(TABLE)):
        TABLE[i] = (TABLE[i] + 1) % 1000
    return 0


def run_grid():
    t = 0
    for row in GRID:
        for x in row:
            if x > 3:
                t += x
    return t


def run_names():
    n = 0
    for s in WORDS:
        if s == "ab3":
            n += 1
    return n


def run_dict():
    t = 0
    for k in KEYS:
        t += COUNTS[k]
    return t


def run_builtin():
    return sum(TABLE) + max(TABLE)


def run_fill():
    xs = []
    for i in range(1000):
        xs.append(i)
    return len(xs)
