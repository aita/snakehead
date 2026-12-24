# SPDX-License-Identifier: MIT
"""Log calls to count (cost.py): `calls.py KIND N` runs N of one kind in a loop."""
import sys

from snakehead import log

kept: list[int] = []


def nothing(n: int) -> None:
    for i in range(n):
        if i < 0:
            print(i)


def off(n: int) -> None:
    for i in range(n):
        log.debug("off", i=i, x=1.5)


def logger_off(n: int) -> None:
    x = log.logger("app")
    for i in range(n):
        x.debug("off", i=i, x=1.5)


def name_off(n: int) -> None:
    # (another name wants DEBUG, so that the call's byte is on)
    log.configure(levels={"other": log.DEBUG})
    x = log.logger("app")
    for i in range(n):
        x.debug("off", i=i, x=1.5)


def json3(n: int) -> None:
    log.configure(sink=log.Json(sys.stderr))
    for i in range(n):
        log.info("on", i=i, x=1.5, name="a name")


def json6(n: int) -> None:
    log.configure(sink=log.Json(sys.stderr))
    for i in range(n):
        log.info("on", i=i, x=1.5, name="a name", j=i, k=i, other="b name")


def text3(n: int) -> None:
    log.configure(sink=log.Text(sys.stderr))
    for i in range(n):
        log.info("on", i=i, x=1.5, name="a name")


def counted(r: log.Record) -> None:
    kept[0] += r.line


def program(n: int) -> None:
    kept.append(0)
    log.configure(sink=counted)
    for i in range(n):
        log.info("on", i=i, x=1.5, name="a name")


def bind(n: int) -> None:
    for i in range(n):
        if log.bind(i=i, x=1.5).name == "":
            print("no name")


def main() -> None:
    kind, n = sys.argv[1], int(sys.argv[2])
    if kind == "nothing":
        nothing(n)
    elif kind == "off":
        off(n)
    elif kind == "logger_off":
        logger_off(n)
    elif kind == "name_off":
        name_off(n)
    elif kind == "json3":
        json3(n)
    elif kind == "json6":
        json6(n)
    elif kind == "text3":
        text3(n)
    elif kind == "program":
        program(n)
    elif kind == "bind":
        bind(n)


if __name__ == "__main__":
    main()
