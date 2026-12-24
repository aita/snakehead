# error: 4:24: a lambda with default values where a Callable[[], int] is expected: mypy --strict rejects it too
from typing import Callable

f: Callable[[], int] = lambda i=3: i
