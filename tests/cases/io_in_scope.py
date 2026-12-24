"""An object whose finalizer is seen (a file, a temporary file or directory) is alive while its variable
is in scope, used again or not, however many collections run."""

import io
import os
import tempfile
from collections.abc import Callable, Iterator
from typing import Protocol

ROOT = "build/io_in_scope.tmp"


def work() -> int:
    """Allocates enough for several collections, in few steps (a collection at each, in the stress run)."""
    total = 0
    for i in range(200):
        total += len(bytes(1_000_000 + i))
    return total


def new_dir(prefix: str) -> tempfile.TemporaryDirectory[str]:
    return tempfile.TemporaryDirectory(prefix=prefix, dir=ROOT)


class Holder:
    def __init__(self, path: str) -> None:
        self.file = open(path, "w")
        self.name = path


class Outer:
    def __init__(self, path: str) -> None:
        self.holder = Holder(path)


def directory() -> None:
    d = new_dir("job")
    p = os.path.join(d.name, "x")
    with open(p, "w") as f:
        f.write("x")
    work()
    print("directory", os.path.exists(p))


def temporary() -> None:
    f = tempfile.NamedTemporaryFile(dir=ROOT)
    name = f.name
    work()
    print("temporary", os.path.exists(name))


def descriptor() -> None:
    log = open(ROOT + "/log.txt", "w")
    fd = log.fileno()
    work()
    with open(ROOT + "/db.txt", "w") as db:
        os.write(fd, b"to the log")
        work()
        db.write("db")
    with open(ROOT + "/db.txt") as back:
        print("descriptor", back.read(), os.path.getsize(ROOT + "/log.txt"))


def parameter(f: io.TextIOWrapper) -> None:
    fd = f.fileno()
    work()
    print("parameter", os.fstat(fd).st_size)


def held() -> None:
    outer = Outer(ROOT + "/held.txt")
    fd = outer.holder.file.fileno()
    files = [open(ROOT + "/one.txt", "w"), open(ROOT + "/two.txt", "w")]
    fds = [f.fileno() for f in files]
    first, second = open(ROOT + "/three.txt", "w"), 3
    third = first.fileno()
    maybe: io.TextIOWrapper | None = open(ROOT + "/four.txt", "w")
    fourth = maybe.fileno() if maybe is not None else -1
    work()
    print("held", [os.fstat(n).st_size for n in [fd] + fds + [third, fourth]], second)


def workdir() -> Iterator[str]:
    d = tempfile.TemporaryDirectory(dir=ROOT)
    yield d.name
    print("workdir's end", os.path.isdir(d.name))


class Named(Protocol):
    def path(self) -> str: ...


class Job:
    def __init__(self) -> None:
        self.dir = tempfile.TemporaryDirectory(dir=ROOT)

    def path(self) -> str:
        return self.dir.name


class Steps:
    def __init__(self, steps: Iterator[str]) -> None:
        self.steps = steps


def maker() -> Callable[[], str]:
    d = tempfile.TemporaryDirectory(dir=ROOT)
    return lambda: d.name


def indirect() -> None:
    g = workdir()
    p = next(g)
    named: Named = Job()
    q = named.path()
    call = maker()
    r = call()
    steps = Steps(workdir())
    s = next(steps.steps)
    work()
    print("indirect", [os.path.isdir(x) for x in [p, q, r, s]])


def main() -> None:
    os.makedirs(ROOT, exist_ok=True)
    directory()
    temporary()
    descriptor()
    parameter(open(ROOT + "/param.txt", "w"))
    held()
    indirect()


main()
for name in sorted(os.listdir(ROOT)):
    if name.endswith(".txt"):
        os.remove(os.path.join(ROOT, name))
