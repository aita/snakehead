# error: 6:14: expected str, got int
from snakehead import log


def main() -> None:
    log.info(3)
