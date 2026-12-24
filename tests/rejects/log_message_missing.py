# error: 6:5: log.info() takes 1 positional argument (0 given)
from snakehead import log


def main() -> None:
    log.info(a=1)
