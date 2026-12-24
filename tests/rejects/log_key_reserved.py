# error: 6:19: log.info(level=...): level is a key of every record's own
from snakehead import log


def main() -> None:
    log.info("m", level=3)
