"""An import that is not there when the program is compiled: its except clause runs."""

try:
    import numpy as np
except ImportError:
    HAVE_NUMPY = False
else:
    HAVE_NUMPY = True

try:
    from accelerated.fast import run
except ImportError:

    def run() -> int:
        return 1


print(HAVE_NUMPY, run())
