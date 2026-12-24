# error: 6:5: snakehead.log has no critical: write log.log(log.CRITICAL, ...)
from snakehead import log


def main() -> None:
    log.critical("m")
