"""try: import m / except ImportError, in the modules of a program."""

import compat
from compat import HAVE_FAST, math, thrice, twice
from pkg import SPEED, fill

try:
    from accelerated import run
except ImportError:
    run = fill

try:
    import json
except ImportError:
    print("never")
else:
    print(json.dumps([1, 2]))

print(HAVE_FAST, twice(4), thrice(5), compat.fast.twice(1), math.sqrt(16.0), compat.LEVEL)
print(SPEED, fill(3), run(2))
