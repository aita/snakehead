# snakehead: mode=python
# The open() of a Path whose type the compiler does not know.
import pathlib
import tempfile


def go(p):
    with p.open("w") as f:
        f.write("ab\nc")
    with p.open() as f:
        print([line for line in f])
    f = p.open(encoding="utf-8")
    for line in f:
        print(repr(line))
    f.close()   # (Windows removes no file that is open, and one let go of is closed later than CPython's)
    with p.open("ab") as f:
        f.write(b"zz")
    for mode in ("r", "rb"):
        with p.open(mode) as f:
            print(f.read())
    p.unlink()
    try:
        p.open()
    except FileNotFoundError as e:
        print(e.errno, e.strerror)


with tempfile.TemporaryDirectory() as d:
    go(pathlib.Path(d) / "x.txt")
