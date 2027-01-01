"""A module of the user's paths (lib/, paths in [build] of snakehead.toml) named like a standard module
shadows it, as one on PYTHONPATH does for CPython, with CPython 3.13's hint: random.py
here. The sys.py and math.py there are ignored, without a warning: CPython's sys and math are
built in, found before sys.path."""

import math
import random
import sys

print(random.SEED, math.floor(2.5), file=sys.stdout)
