"""Files the program never names: closed when the statement or the loop is done with them."""

import os
from pathlib import Path

ROOT = "build/io_unnamed.tmp"


def free() -> int:
    """The lowest descriptor free: the same as before if everything is closed."""
    fd = os.dup(1)
    os.close(fd)
    return fd


def first(path: str) -> str:
    for line in open(path):
        return line
    return ""


def fails(n: int) -> str:
    if n > 0:
        raise ValueError(n)
    return "x"


def loops(path: str) -> None:
    before = free()
    for line in open(path):
        print(repr(line), free() - before)
        if line == "two\n":
            break
    print("break", free() - before)
    for i, line in enumerate(open(path)):
        print(i, repr(line))
    print("enumerate", free() - before)
    print(first(path), free() - before)
    try:
        for line in open(path):
            fails(1)
    except ValueError as e:
        print("raised", e, free() - before)
    print([line.strip() for line in open(path)], free() - before)
    print(list(open(path)), sorted(open(path)), free() - before)
    print(sum([len(line) for line in open(path, "rb")]), free() - before)
    print(next(open(path)), next(open(path, "rb")), free() - before)
    print(next(open(path), "none"), next(open("/dev/null" if os.name == "posix" else "nul"), "none"), free() - before)
    print({line[0]: len(line) for line in open(path)}, any(line == "two\n" for line in open(path)), free() - before)
    for line in open(path):
        for other in open(path):
            if other == line:
                print("same", other.strip())
    else:
        print("else", free() - before)


def statements(path: str) -> None:
    before = free()
    open(path, "w").write("one\ntwo\nthree\n")
    print(open(path).read(), os.path.getsize(path) > 0, free() - before)
    print(open(path, "rb").read(3), open(path).readline(), open(path).readlines(), free() - before)
    open(path, "a").writelines(["four\n", "five\n"])
    print(len(open(path).read()), open(path, "rb").read()[:3], free() - before)
    try:
        open(path, "a").write(fails(1))
    except ValueError as e:
        print("argument", e, free() - before)
    try:
        open(path).write("x")
    except OSError as e:
        print("method", e, free() - before)
    print("six", file=open(path, "a"))
    print(open(path).read().split(), free() - before)
    open(path + ".new", "w")
    print(os.path.getsize(path + ".new"), free() - before)
    os.remove(path + ".new")
    print(Path(path).open().readline(), free() - before)
    for line in Path(path).open():
        print(line.strip())
    print("path", free() - before)


def main() -> None:
    os.makedirs("build", exist_ok=True)
    statements(ROOT)
    loops(ROOT)
    os.remove(ROOT)


main()
