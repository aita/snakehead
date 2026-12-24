"""pathlib, against CPython's: the parts of a path, on both systems' rules, and the files."""

import os
import shutil
import sys
from collections.abc import Callable, Iterator
from pathlib import Path, PurePath, PurePosixPath, PureWindowsPath

ROOT = Path("build/std_pathlib.tmp")


def attempt(what: str, f: Callable[[], str]) -> None:
    try:
        print(what, f())
    except (ValueError, OSError, NotImplementedError) as e:
        print(what, type(e).__name__, str(e).replace("\\\\", "/"))


def attempt_none(what: str, f: Callable[[], None]) -> None:
    try:
        f()
        print(what)
    except OSError as e:
        print(what, type(e).__name__, str(e).replace("\\\\", "/"))


def names(paths: Iterator[Path]) -> list[str]:
    return sorted([p.as_posix() for p in paths])


def show(p: PurePath) -> None:
    print(repr(p), str(p), p.drive, p.root, p.anchor, p.parts, p.name, p.stem, p.suffix, p.suffixes, p.is_absolute(), p.as_posix())
    print("  ", repr(p.parent), [str(q) for q in p.parents])


def flavours() -> None:
    w = PureWindowsPath("c:\\a\\b")
    p = PurePosixPath("x", "y")
    print(repr(PurePosixPath(w)), repr(PureWindowsPath(p)), repr(p / w), repr(w / p), repr(PurePosixPath("z", w, "a\\b")), p.joinpath(w), w.joinpath(p, "q/r"))
    print(PurePosixPath("c:/a/b/c").is_relative_to(w), PurePosixPath(PureWindowsPath("a/b")).parts, w.match("A/B"))


def pure() -> None:
    for text in ["", ".", "a", "a/b", "/", "//", "///a", "//a/b", "a//b/./c/", "../x", "a/..", ".x", "x.", "a.tar.gz", "..a", "a/.b.c", "/a/b.txt"]:
        show(PurePosixPath(text))
    for text in ["", "c:", "c:a", "c:/", "C:\\a\\b.txt", "\\a", "//server/share", "//server/share/x/y", "a/b\\c", "\\\\?\\C:\\x", "x:y:z"]:
        show(PureWindowsPath(text))
    p = PurePosixPath("a/b.txt")
    print(p / "c", "z" / p, p / "/abs", p.joinpath("x", "y"), p / PurePosixPath("q"), PurePosixPath("a", "b", "/c", "d"))
    print(p.with_name("n"), p.with_stem("s"), p.with_suffix(".md"), p.with_suffix(""), p.with_segments("k", "l"))
    print(p == PurePosixPath("a//b.txt"), p != PurePosixPath("a"), PureWindowsPath("A/b") == PureWindowsPath("a\\B"), p < PurePosixPath("a/c"))
    print(hash(PureWindowsPath("A")) == hash(PureWindowsPath("a")), len({p, PurePosixPath("a/b.txt"), PurePosixPath("c")}))
    print(sorted([PurePosixPath("b"), PurePosixPath("a/z"), PurePosixPath("a.b"), PurePosixPath("a")]))
    q = PurePosixPath("/a/b/c")
    print(q.relative_to("/a"), q.is_relative_to("/a/b"), q.is_relative_to("/x"), q.relative_to("/a/x/y", walk_up=True), q.relative_to(q))
    attempt("relative_to", lambda: str(q.relative_to("/x")))
    attempt("relative_to", lambda: str(q.relative_to("x", walk_up=True)))
    attempt("relative_to", lambda: str(q.relative_to("/x/..", walk_up=True)))
    for name in ["", ".", "a/b"]:
        attempt("with_name", lambda: str(p.with_name(name)))
    attempt("with_name", lambda: str(PurePosixPath("/").with_name("x")))
    attempt("with_suffix", lambda: str(p.with_suffix("txt")))
    attempt("with_stem", lambda: str(p.with_stem("")))
    for pattern in ["*.txt", "a/*", "b.*", "/a/*", "x/*.txt", "**", "**/*.txt", "a/**", "*/*", "*", "A/B.TXT"]:
        print(pattern, p.match(pattern), p.full_match(pattern), p.match(pattern, case_sensitive=False), PureWindowsPath("a/b.txt").full_match(pattern))
    for text in ["/a", "/srv/x", "a", "/"]:
        for pattern in ["*/a", "*/*", "**/*", "/**", "/*", "?/a", "**", "/**/*", "*", "?a", "*a", "[!b]/a"]:
            print(text, pattern, PurePosixPath(text).match(pattern), PurePosixPath(text).full_match(pattern))
    attempt("match", lambda: str(p.match("")))
    print(os.fspath(p), f"{p}", str(p.parents[0]), p.parents[-1], len(q.parents), q.parents[1:])


def files() -> None:
    shutil.rmtree(ROOT, ignore_errors=True)
    print(ROOT.exists(), ROOT.is_dir())
    (ROOT / "sub" / "deep").mkdir(parents=True)
    a = ROOT / "a.txt"
    print(a.write_text("one\ntwo é\n", encoding="utf-8", newline=""), repr(a.read_text(encoding="utf-8")), a.stat().st_size, a.read_bytes())
    print((ROOT / "b.bin").write_bytes(b"\0\1"), (ROOT / "b.bin").read_bytes())
    with a.open("a", encoding="utf-8") as f:
        f.write("three\n")
    with a.open(encoding="utf-8") as f:
        for line in f:
            print(repr(line))
    with (ROOT / "b.bin").open("rb") as g:
        print(g.read(1))
    print(a.exists(), a.is_file(), a.is_dir(), a.is_symlink(), a.is_fifo(), (ROOT / "none").is_file(), ROOT.is_dir(), Path(".").is_mount())
    (ROOT / "sub" / "x.py").touch()
    (ROOT / "sub" / "deep" / "y.py").touch(exist_ok=False)
    (ROOT / "sub" / ".hidden").touch()
    attempt_none("touch", lambda: (ROOT / "sub" / "x.py").touch(exist_ok=False))
    print(names(ROOT.iterdir()), [type(p).__name__[-4:] for p in ROOT.iterdir()][:1])
    for pattern in ["*", "*.txt", "**/*.py", "**", "*/", "sub/*", "sub/deep/y.py", "none", "**/deep", "sub/../a.txt", "*/*/*", "**/", "[ab].*"]:
        print(pattern, names(ROOT.glob(pattern)))
    print(names(ROOT.rglob("*.py")), names(ROOT.rglob("*")), names(ROOT.rglob("")))
    print(names(ROOT.glob("A.TXT", case_sensitive=True)), names(ROOT.glob("A.TXT", case_sensitive=False)))
    attempt("glob", lambda: str(names(ROOT.glob(""))))
    attempt("glob", lambda: str(names(ROOT.glob("/x"))))
    for top_down in (True, False):
        for here, dirs, found in ROOT.walk(top_down):
            print(here.as_posix(), sorted(dirs), sorted(found))
    attempt("iterdir", lambda: str(names((ROOT / "none").iterdir())))
    attempt("read", lambda: (ROOT / "none").read_text())
    attempt_none("mkdir", lambda: ROOT.mkdir())
    ROOT.mkdir(exist_ok=True)
    attempt_none("mkdir", lambda: (ROOT / "q" / "r").mkdir())
    attempt_none("mkdir", lambda: a.mkdir(exist_ok=True))
    attempt_none("unlink", lambda: (ROOT / "none").unlink())
    (ROOT / "none").unlink(missing_ok=True)
    moved = a.rename(ROOT / "c.txt")
    print(moved.as_posix(), a.exists(), moved.replace(ROOT / "d.txt").as_posix())
    d = ROOT / "d.txt"
    print(d.copy(ROOT / "e.txt").as_posix(), d.copy_into(ROOT / "sub").read_text(encoding="utf-8") == d.read_text(encoding="utf-8"))
    print(names((ROOT / "sub").copy(ROOT / "sub2").rglob("*")))
    print((ROOT / "e.txt").move(ROOT / "f.txt").as_posix(), (ROOT / "f.txt").move_into(ROOT / "sub").as_posix())
    attempt("copy", lambda: str(d.copy(d)))
    attempt("copy", lambda: str((ROOT / "sub").copy(ROOT / "sub" / "in")))
    print(d.samefile(ROOT / "sub" / ".." / "d.txt"), d.absolute() == Path.cwd() / d, d.resolve() == Path(os.path.realpath(str(d))))
    print(Path("~").expanduser() == Path.home(), Path("x/~").expanduser().as_posix(), (Path.cwd() / "x y").as_uri()[-6:])
    if sys.platform != "win32":
        link = ROOT / "link"
        link.symlink_to("d.txt")
        print(link.is_symlink(), link.readlink(), link.resolve() == d.resolve(), link.lstat().st_size, link.exists(follow_symlinks=False))
        (ROOT / "dirlink").symlink_to("sub", target_is_directory=True)
        print(names(ROOT.glob("**/x.py")), names(ROOT.glob("**/x.py", recurse_symlinks=True)), names(ROOT.glob("dirlink/*.py")))
        d.chmod(0o600)
        print(oct(d.stat().st_mode), Path("/a b/é").as_uri(), repr(Path("a")))
    (ROOT / "hard").hardlink_to(d)
    print((ROOT / "hard").stat().st_nlink)
    attempt_none("rmdir", lambda: (ROOT / "none").rmdir())
    shutil.rmtree(ROOT)
    print(ROOT.exists(), {Path("a"): 1}[Path("a")], os.path.join(Path("a"), "b").replace("\\", "/"))


pure()
flavours()
files()
