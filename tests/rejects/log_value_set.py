# error: 6:21: a log value: a set has no order; pass sorted(s)
from snakehead import log


def main() -> None:
    log.info("m", s={1, 2})
