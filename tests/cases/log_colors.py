# SPDX-License-Identifier: MIT
"""snakehead.log.Text(color=True): the level's colour, and what is dim."""
from snakehead import log


class Out:
    def write(self, s: str, /) -> int:
        print(s.replace("\x1b", "^"), end="")
        return len(s)


def main() -> None:
    log.configure(sink=log.Text(Out(), color=True, time=False), level=0)
    for level in (5, 10, 15, 20, 30, 35, 40, 50, 60):
        log.log(level, "m", key="v", d={"x": 1})
    try:
        raise KeyError("k")
    except KeyError as e:
        e.add_note("noted")
        try:
            raise ValueError() from e
        except ValueError as f:
            log.error("failed", error=f, after=[1])


if __name__ == "__main__":
    main()
