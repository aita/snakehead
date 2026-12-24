# SPDX-License-Identifier: MIT
"""snakehead.log: a record is one line, whatever its strs hold."""
from snakehead import log


class Out:
    def __init__(self) -> None:
        self.text = ""

    def write(self, s: str, /) -> int:
        self.text += s
        return len(s)


BAD = ["a\nb", "\x1b[2J", "\r", "x\u2028y\u2029z", "\u0085", "\x00", "\x7f", "\u202e", chr(0xDC80), "\\n", "\ufeff", "a\u00a0b", "plain"]


def main() -> None:
    text, json = Out(), Out()
    log.configure(sink=log.tee((0, log.Text(text, time=False)), (0, log.Json(json))))
    for s in BAD:
        log.info(s, v=s, d={s: 1})
        log.logger(s).info("m")
        try:
            raise ValueError(s)
        except ValueError as e:
            log.error("e", error=e)
    lines = text.text.split("\n")
    # three records each, the last with two lines of a traceback below it
    print(len(lines) - 1, len(BAD) * 5, len(text.text.splitlines()), text.text.isascii())
    print(sum([1 for line in lines if line.startswith("  ")]), len(BAD) * 2)
    print(len(json.text.split("\n")) - 1, len(BAD) * 3)
    for line in lines:
        print(line)
    for line in json.text.split("\n"):
        if line:
            print(ascii_only(line[line.index(",") + 1:]))


def ascii_only(s: str) -> str:
    return "".join([c if " " <= c <= "~" else f"<{ord(c):x}>" for c in s])


if __name__ == "__main__":
    main()
