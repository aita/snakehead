# SPDX-License-Identifier: MIT
# snakehead: dynamic
from math import floor, sqrt
import os.path as paths

from shapes import Square as Shape


def steps(n):
    return [floor(sqrt(i)) for i in range(n)]
