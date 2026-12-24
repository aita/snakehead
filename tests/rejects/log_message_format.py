# error: 6:5: log.info() takes 1 positional argument and values by keyword (2 given)
from snakehead import log


def main() -> None:
    log.info("loaded %s", "x")
