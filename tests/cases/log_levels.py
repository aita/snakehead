# SPDX-License-Identifier: MIT
"""snakehead.log: levels by a name's prefix, and configure() changing them while the program runs."""
from snakehead import log


class Out:
    def write(self, s: str, /) -> int:
        print(s, end="")
        return len(s)


NAMES = ["app", "app.db", "app.db.pool", "app.dbx", "other", ""]


def each(what: str) -> None:
    print("--", what)
    for name in NAMES:
        x = log.logger(name)
        x.debug("d")
        x.info("i")
        x.warning("w")
    log.debug("own d")
    log.info("own i")
    log.warning("own w")


def main() -> None:
    log.configure(sink=log.Text(Out(), time=False))
    each("as it starts")
    log.configure(level=log.WARNING)
    each("level=WARNING")
    log.configure(levels={"app.db": log.DEBUG, "app": log.ERROR})
    each("levels")
    log.configure(level=log.DEBUG)
    each("level=DEBUG, the levels kept")
    log.configure(levels={"log_levels": log.WARNING})
    each("this module's own")
    log.configure(levels={}, level=log.CRITICAL + 1)
    each("none")
    log.configure(level=-5)
    log.log(-5, "below zero")
    log.log(-6, "off")
    log.log(0, "zero")
    log.log(9, "nine")
    log.log(11, "eleven")
    log.log(50, "critical")
    log.log(55, "above it")


if __name__ == "__main__":
    main()
