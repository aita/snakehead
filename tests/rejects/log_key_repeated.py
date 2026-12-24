# error: 6:24: keyword argument repeated: a
from snakehead import log


def main() -> None:
    log.info("m", a=1, a=2)
