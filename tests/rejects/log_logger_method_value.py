# error: 8:32: Logger.info as a value is not supported: a call says its own place
from collections.abc import Callable

from snakehead import log


def main() -> None:
    f: Callable[[str], None] = log.bind(a=1).info
    f("x")
