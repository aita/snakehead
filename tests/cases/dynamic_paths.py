# snakehead: mode=python
"""A path of no known type given to os.path, open(), pathlib and shutil: a str, a Path, an object with __fspath__."""
import pathlib
def f(a, b): return a / b
print(f(4, 2), f(pathlib.Path("a"), "x"), f(pathlib.Path("a"), pathlib.Path("q")), f("z", pathlib.Path("q")))
import os, pathlib
def f1(a, b): return os.path.join(a, b), os.path.exists(a), pathlib.Path(a), pathlib.Path(a, b), os.path.basename(a), os.fspath(a)
for x in ["/tmp", pathlib.Path("/tmp")]: print(f1(x, "b"))
import shutil, os, pathlib, glob, fnmatch
class P:
    def __fspath__(self): return "/tmp/zz"
def f3(a): return os.path.basename(a), os.path.join(a, "q"), pathlib.Path("b") / a
x = 1; x = P()
print(f3(x), f3("a"))
