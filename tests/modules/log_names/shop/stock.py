# SPDX-License-Identifier: MIT
from enum import Enum

from snakehead import log
from snakehead.log import Logger, Record


class StockError(Exception):
    pass


class Size(Enum):
    SMALL = 1


shelf: Logger = log.bind(shelf=7)


def take(n: int) -> int:
    log.info("taking", n=n, size=Size.SMALL)
    shelf.debug("a bound logger is this module's")
    if n > 3:
        raise StockError(f"only 3, not {n}")
    return 3 - n


def short(r: Record) -> str:
    return f"{r.logger} {r.msg} {r.file}:{r.line} {r.func}"
