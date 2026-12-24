# error: 7:19: ** in a call of log.info() is not supported: the keys are written at the call
from snakehead import log


def main() -> None:
    d = {"a": 1}
    log.info("m", **d)
