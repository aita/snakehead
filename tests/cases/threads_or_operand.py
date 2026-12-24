# SPDX-License-Identifier: MIT
# `h.s or "zz"` while another thread sets h.s to None and back: one read, so a str either way.
from threading import Thread


class H:
    def __init__(self) -> None:
        self.s: str | None = "abc"


def flip(h: H) -> None:
    for i in range(200000):
        h.s = None if i % 2 == 0 else "abc"


def main() -> None:
    h = H()
    t = Thread(target=flip, args=(h,))
    t.start()
    bad = 0
    for _ in range(200000):
        s = h.s or "zz"
        if len(s) == 0:
            bad += 1
    t.join()
    print(bad, h.s)


main()
