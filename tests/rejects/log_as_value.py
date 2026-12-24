# error: 8:32: log.info as a value is not supported: a call says its own place
from collections.abc import Callable

from snakehead import log


def main() -> None:
    f: Callable[[str], None] = log.info
    f("x")
