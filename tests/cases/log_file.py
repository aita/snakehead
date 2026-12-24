# SPDX-License-Identifier: MIT
"""log.File: lines at the end of a file, one that starts anew at a size, one path opened twice, and what fails."""
import os
import sys
import tempfile

from snakehead import log


def shown(path: str) -> None:
    with open(path, encoding="utf-8") as f:
        for line in f:
            if line.startswith("{"):
                line = "{" + line[line.index(",") + 1:]
            elif line[2] == ":":
                line = line[13:]
            print(os.path.basename(path), line, end="")


def kinds(d: str) -> None:
    path = os.path.join(d, "a.log")
    with open(path, "w", encoding="utf-8") as f:
        f.write("{,before}\n")
    log.configure(sink=log.tee((log.INFO, log.File(path)), (log.ERROR, log.File(os.path.join(d, "b.log"), text=True))))
    log.info("one", n=1, name="é\n")
    try:
        raise ValueError("no")
    except ValueError as e:
        log.error("two", error=e)
    # the same file, as text too
    log.configure(sink=log.pipe(log.File(path, text=True), lambda r: r.with_values(more=[1])))
    log.warning("three")
    shown(path)
    shown(os.path.join(d, "b.log"))


def sizes(d: str) -> None:
    path = os.path.join(d, "r.log")
    log.configure(sink=log.File(path, max_bytes=400, keep=2))
    for i in range(12):
        log.info("m", i=i, pad="x" * 60)
    log.info("longer than all of it", pad="y" * 500)
    log.info("after")
    print(sorted(n for n in os.listdir(d) if n.startswith("r.log")))
    for name in ("r.log.2", "r.log.1", "r.log"):
        with open(os.path.join(d, name), encoding="utf-8") as f:
            print(name, [line[line.index('"msg"'):line.index(',"pad"') if '"pad"' in line else line.index(',"file"')] for line in f])


def moved(d: str) -> None:
    path = os.path.join(d, "m.log")
    log.configure(sink=log.File(path))
    log.info("first")
    os.rename(path, path + ".old")
    log.info("into the file that was moved")
    log.configure(sink=log.File(path))
    log.info("into a new one")
    shown(path + ".old")
    shown(path)


def relative(d: str) -> None:
    here = os.getcwd()
    os.chdir(d)
    log.configure(sink=log.File("rel.log", max_bytes=1))
    os.chdir(here)
    log.info("a")
    log.info("b")
    shown(os.path.join(d, "rel.log.1"))
    shown(os.path.join(d, "rel.log"))


def fails(d: str) -> None:
    for path in (os.path.join(d, "none", "x.log"), d, "a\0b"):
        try:
            log.File(path)
        except (OSError, ValueError) as e:
            print(type(e).__name__, str(e).replace(repr(d)[1:-1], "D"))
    try:
        log.File(os.path.join(d, "x"), keep=0)
    except ValueError as e:
        print(e)
    print(os.path.exists(os.path.join(d, "x")))
    # a rename that cannot be: the file is written on
    path = os.path.join(d, "s.log")
    os.makedirs(os.path.join(path + ".1", "full"))
    log.configure(sink=log.File(path, max_bytes=1, keep=1))
    log.info("a")
    log.info("b")
    shown(path)


def main() -> None:
    # (Windows removes and renames no open file, and a log's stay open: docs/design/log.md)
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=sys.platform == "win32") as d:
        kinds(d)
        sizes(d)
        if sys.platform != "win32":
            moved(d)
        relative(d)
        fails(d)
        log.configure(sink=log.stderr())


if __name__ == "__main__":
    main()
