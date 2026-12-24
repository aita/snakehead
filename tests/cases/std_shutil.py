"""shutil, against CPython's: copies, trees, move, rmtree and which."""

import io
import os
import shutil
import sys
from collections.abc import Callable

ROOT = "build/std_shutil.tmp"


def write(path: str, text: str) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", newline="") as f:
        f.write(text)


def tree(path: str) -> list[str]:
    found: list[str] = []
    for top, dirs, files in os.walk(path):
        dirs.sort()
        for name in files:
            p = os.path.join(top, name)
            with open(p, newline="") as f:
                found.append(p.replace(os.sep, "/") + "=" + f.read())
        for name in dirs:
            found.append(os.path.join(top, name).replace(os.sep, "/") + "/")
    return sorted(found)


def attempt(what: str, f: Callable[[], str]) -> None:
    try:
        print(what, repr(f()).replace("\\\\", "/"))
    except OSError as e:
        print(what, type(e).__name__, str(e).replace("\\\\", "/").replace("\\", "/"))


def copy_there(a: str, b: str) -> str:
    print("copying", a.replace(os.sep, "/"))
    return shutil.copyfile(a, b)


def failed(func: Callable[[str], None], path: str, exc: BaseException) -> None:
    print("onexc", type(exc).__name__, path.replace(os.sep, "/"))


def removed(path: str) -> str:
    shutil.rmtree(path)
    return "removed"


def main() -> None:
    shutil.rmtree(ROOT, ignore_errors=True)
    a = ROOT + "/a.txt"
    write(a, "first\n" * 1000)
    print(shutil.copyfile(a, ROOT + "/b.txt"), os.path.getsize(ROOT + "/b.txt"))
    os.mkdir(ROOT + "/dir")
    print(shutil.copy(a, ROOT + "/dir").replace("\\", "/"), sorted(os.listdir(ROOT + "/dir")))
    os.utime(a, (1000000000, 1000000001.5))
    print(shutil.copy2(a, ROOT + "/c.txt"), os.stat(ROOT + "/c.txt").st_mtime)
    if sys.platform != "win32":
        os.chmod(a, 0o640)
        shutil.copymode(a, ROOT + "/b.txt")
        shutil.copystat(a, ROOT + "/c.txt")
        print(oct(os.stat(ROOT + "/b.txt").st_mode), oct(os.stat(ROOT + "/c.txt").st_mode))
    attempt("same", lambda: shutil.copyfile(a, a))
    attempt("none", lambda: shutil.copyfile(ROOT + "/none", ROOT + "/x"))
    attempt("no directory", lambda: shutil.copyfile(a, ROOT + "/none/x"))
    write(ROOT + "/empty", "")
    print(shutil.copyfile(ROOT + "/empty", ROOT + "/empty2"), os.path.getsize(ROOT + "/empty2"))

    one = io.BytesIO(b"bytes" * 3)
    two = io.BytesIO()
    shutil.copyfileobj(one, two, 4)
    print(two.getvalue())
    text = io.StringIO("text" * 3)
    text2 = io.StringIO()
    shutil.copyfileobj(text, text2)
    print(text2.getvalue())

    src = ROOT + "/src"
    for name in ["one.py", "two.txt", "sub/three.py", "sub/deep/four.txt", "skip/five.py", "n.pyc"]:
        write(src + "/" + name, name)
    print(shutil.copytree(src, ROOT + "/dst"), tree(ROOT + "/dst"))
    attempt("again", lambda: shutil.copytree(src, ROOT + "/dst"))
    print(shutil.copytree(src, ROOT + "/dst", dirs_exist_ok=True))
    shutil.copytree(src, ROOT + "/some", ignore=shutil.ignore_patterns("*.pyc", "skip"))
    print(tree(ROOT + "/some"))
    shutil.copytree(ROOT + "/src/sub/deep", ROOT + "/by", copy_function=copy_there)
    if sys.platform != "win32":
        os.symlink("one.py", src + "/link")
        os.symlink("sub", src + "/linkdir")
        os.symlink("nowhere", src + "/dangling")
        shutil.copytree(src, ROOT + "/links", symlinks=True)
        print(sorted(os.listdir(ROOT + "/links")), os.readlink(ROOT + "/links/link"), os.path.islink(ROOT + "/links/linkdir"))
        attempt("dangling", lambda: shutil.copytree(src, ROOT + "/links2"))
        shutil.copytree(src, ROOT + "/links3", ignore_dangling_symlinks=True)
        print(os.path.isfile(ROOT + "/links3/link"), os.path.islink(ROOT + "/links3/link"), sorted(os.listdir(ROOT + "/links3")))
        try:
            shutil.rmtree(src + "/linkdir")
        except OSError as e:
            print("rmtree of a link", type(e).__name__)
        attempt("rmtree of a file", lambda: removed(a))
        shutil.rmtree(src + "/linkdir", onexc=failed)
        shutil.rmtree(ROOT + "/links")
        print(sorted(os.listdir(src + "/sub")))

    print(shutil.move(ROOT + "/b.txt", ROOT + "/moved.txt"), os.path.exists(ROOT + "/b.txt"))
    print(shutil.move(ROOT + "/moved.txt", ROOT + "/dir").replace("\\", "/"))
    write(ROOT + "/moved.txt", "x")
    attempt("move over", lambda: shutil.move(ROOT + "/moved.txt", ROOT + "/dir"))
    print(shutil.move(ROOT + "/some/", ROOT + "/dir").replace("\\", "/"), tree(ROOT + "/dir/some"))
    attempt("into itself", lambda: shutil.move(ROOT + "/dir", ROOT + "/dir/some"))

    if sys.platform != "win32":
        # what cannot be removed (but by root): rmtree stops there, or tells of each
        for name in ["a", "b/x", "b/y", "c/z", "d/in/w", "e"]:
            write(ROOT + "/fixed/" + name, name)
        for name in ["b", "d/in"]:
            os.chmod(ROOT + "/fixed/" + name, 0o500)
        write(ROOT + "/stuck/b/x", "x")
        os.chmod(ROOT + "/stuck/b", 0o500)
        attempt("stuck", lambda: removed(ROOT + "/stuck"))   # (one failure: which is first is the system's order)
        if os.path.exists(ROOT + "/stuck"):
            os.chmod(ROOT + "/stuck/b", 0o700)
        told: list[str] = []
        shutil.rmtree(ROOT + "/fixed", onexc=lambda function, path, e: told.append(f"{path} {type(e).__name__} {e}"))
        print(sorted(told))
        if os.path.exists(ROOT + "/fixed"):
            print(tree(ROOT + "/fixed"))
            for name in ["b", "d/in"]:
                if os.path.exists(ROOT + "/fixed/" + name):
                    os.chmod(ROOT + "/fixed/" + name, 0o700)
    attempt("rmtree none", lambda: removed(ROOT + "/none"))
    shutil.rmtree(ROOT + "/none", ignore_errors=True)
    shutil.rmtree(ROOT + "/none", onexc=failed)

    usage = shutil.disk_usage(ROOT)
    print(usage.total >= usage.used > 0, usage.free > 0)
    os.environ["COLUMNS"] = "33"
    os.environ["LINES"] = "44"
    print(shutil.get_terminal_size())
    if sys.platform != "win32":
        write(ROOT + "/bin/tool", "#!/bin/sh\n")
        print(shutil.which("tool", path=ROOT + "/none:" + ROOT + "/bin"))
        os.chmod(ROOT + "/bin/tool", 0o755)
        print(shutil.which("tool", path=ROOT + "/none:" + ROOT + "/bin"), shutil.which("tool", path=""), shutil.which(ROOT + "/bin/tool"))
    print(shutil.which("no such tool"))
    shutil.rmtree(ROOT)
    print(os.path.exists(ROOT))


main()
