# SPDX-License-Identifier: MIT
"""A field of two words in a class without a method that is overridden, and a class below it that has one, in a program with
threads: the object's header stays where the collector looks for it."""
import threading


class Base:
    def __init__(self, v: int | str) -> None:
        self.v = v


class Sub(Base):
    def name(self) -> str:
        return f"sub {self.v}"


class Deep(Sub):
    def __init__(self, v: int | str, w: tuple[int, int]) -> None:
        super().__init__(v)
        self.w = w

    def name(self) -> str:
        return f"deep {self.v} {self.w}"


def fill(out: list[Sub], k: int) -> None:
    for i in range(200):
        out[k * 200 + i] = Sub(i) if i % 2 else Deep(str(i), (k, i))


def main() -> None:
    out: list[Sub] = [Sub(0)] * 800
    ts = [threading.Thread(target=fill, args=(out, k)) for k in range(4)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(sum(len(s.name()) for s in out), out[1].name(), out[798].name())


main()
