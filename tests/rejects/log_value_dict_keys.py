# error: 7:21: a dict's keys must be strs, not those of a dict[int, int]
from snakehead import log


def main() -> None:
    d = {1: 2}
    log.info("m", d=d)
