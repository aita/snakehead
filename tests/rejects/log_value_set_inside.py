# error: 7:22: a log value: a set has no order; pass sorted(s)
from snakehead import log


def main() -> None:
    xs = [{1}, {2}]
    log.info("m", xs=xs)
