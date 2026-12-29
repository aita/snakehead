# SPDX-License-Identifier: MIT
"""The paths that iterdir() and glob() give of a directory named in several ways, and names against patterns of one *."""

import fnmatch
import os
import shutil
from pathlib import Path


class Named(Path):
    pass


def shown(paths: list[Path]) -> None:
    for p in sorted(paths, key=str):
        print(str(p), p.name, p.parent, p.parts, p.suffix, p == Path(str(p)), hash(p) == hash(Path(str(p))), end="; ")
    print()


def main() -> None:
    top = "pathlib_children.tmp"
    shutil.rmtree(top, ignore_errors=True)
    os.makedirs(os.path.join(top, "deep", "er"))
    for name in ["a.py", "b.txt", ".py", "x.y.py", "py", "deep/c.py", "deep/er/d.py"]:
        with open(os.path.join(top, name), "w") as f:
            f.write(name)
    for text in [top, "./" + top, top + "/", top + "/deep/..", os.path.join(top, "deep")]:
        base = Path(text)
        shown(list(base.iterdir()))
        for pattern in ["*.py", "*", "a*", "*/*.py", "**", "**/*.py", "a.py", "d*p", "none*", "?.py", "*.p*", "*.py/", "deep/*"]:
            shown(list(base.glob(pattern)))
    shown([p / "z" for p in Path(top).iterdir()] + [p.with_name("w") for p in Path(top).glob("*.py")])
    shown(list(Named(top).glob("*.txt")))
    here = os.getcwd()
    os.chdir(top)
    shown(list(Path(".").iterdir()) + list(Path().glob("*.py")) + list(Path("deep").iterdir()))
    os.chdir(here)
    print(any(p.parent != Path("/") or str(p) != "/" + p.name for p in Path("/").iterdir()), len(Path("//").parts))
    shutil.rmtree(top)
    for name in ["", "a", "ab", "aab", "ba", "b", "a*b", "aXb", "aB"]:
        print(name, [fnmatch.fnmatchcase(name, p) for p in ["a*b", "*b", "a*", "*", "ab*ab", "", "a**b", "a*b*", "ab"]], fnmatch.filter([name], "a*b"))


main()
