# error: 6:21: a log value of type Callable[[], None] is not supported
from snakehead import log


def main() -> None:
    log.info("m", f=main)
