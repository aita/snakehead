"""print(..., file=EXPR): the values before the file, whose making may empty what they read."""

import os


class W:
    def __init__(self, name: str) -> None:
        print("make", name)

    def write(self, s: str) -> int:
        os.write(1, b"")
        return len(s)


def v(s: str) -> str:
    print("value", s)
    return s


os.makedirs("build", exist_ok=True)
p = "build/cfg"
with open(p, "w") as f:
    f.write("a1b1")
print(open(p).read().replace("1", "3"), end="", file=open(p, "w"))
print(open(p).read())
print(v("a"), v("b"), sep="-", file=W("w"))
os.remove(p)
