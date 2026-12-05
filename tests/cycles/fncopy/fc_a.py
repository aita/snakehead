"""Starts fc_b's generator, assigns x again, then resumes it."""
from collections.abc import Iterator

import fc_b

x: int = 1
it: Iterator[int] = fc_b.gen()
next(it, 0)
x = 2
next(it, 0)
