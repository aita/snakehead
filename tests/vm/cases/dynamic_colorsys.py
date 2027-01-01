# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""colorsys and random.triangular() give back an int as they got it."""
import colorsys
import random
from colorsys import *
vals = [0, 1, 0.5, 0.25]
for a in vals:
    for b in vals:
        for c in vals:
            print(colorsys.rgb_to_hsv(a, b, c), hsv_to_rgb(a, b, c), rgb_to_hls(a, b, c), hls_to_rgb(a, b, c), rgb_to_yiq(a, b, c), yiq_to_rgb(a, b, c))
random.seed(3)
print(random.triangular(1, 1, 1), random.triangular(1, 1), random.triangular(1, 5), random.triangular(1, 5, 2), random.triangular())
