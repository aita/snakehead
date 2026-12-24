# error: 10:21: printing a Plain is not supported yet
from snakehead import log


class Plain:
    pass


def main() -> None:
    log.info("m", p=Plain())
