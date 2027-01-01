# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A log call whose values cannot be a record: a set in dynamic data, a dict's key that is no str, and a __repr__ that
raises SystemExit. No record is written, and the exception goes on from the call."""

import sys

from snakehead import log


class Leaves:
    def __repr__(self) -> str:
        raise SystemExit(3)


class Fails:
    def __repr__(self) -> str:
        raise ValueError("no text")


def values(last):
    return [1, {1, 2}, {"k": {3}}, {1: 2}, [{"a": 1}, {4}], last]


def after() -> str:
    print("after")
    return "x"


def one(k: int, held) -> None:
    try:
        if k == 0:
            log.info("typed", first=[1, 2], held=held, last=Fails())
        elif k == 1:
            log.bind(held=held).info("bound", n=1)
        elif k == 2:
            log.info("inside", held={"a": [1, held]})
        else:
            log.info("leaves", items=[Fails(), Leaves(), Fails()], held=held)
        print(k, "written", after())
    except TypeError as e:
        print(k, "TypeError", e)
    except SystemExit as e:
        print(k, "SystemExit", e.code)


def main() -> None:
    log.configure(sink=log.Text(sys.stdout, time=False))
    for k in range(4):
        for v in values(Leaves()):
            one(k, v)


if __name__ == "__main__":
    main()
