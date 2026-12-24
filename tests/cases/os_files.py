"""os: directories, files by path and by descriptor, stat, links, walk, the environment."""

import errno
import os
import stat

ROOT = "build/os_files.tmp"


class Named:
    def __init__(self, name: str) -> None:
        self.name = name

    def __fspath__(self) -> str:
        return os.path.join(ROOT, self.name)


def fails(what: str, e: OSError) -> None:
    print(what, type(e).__name__, str(e).replace("\\\\", "/"), e.errno == errno.ENOENT)


def clear(top: str) -> None:
    if not os.path.lexists(top):
        return
    for here, dirs, files in os.walk(top, topdown=False):
        for name in files:
            os.remove(os.path.join(here, name))
        for name in dirs:
            p = os.path.join(here, name)
            if os.path.islink(p):
                os.unlink(p)
            else:
                os.rmdir(p)
    os.rmdir(top)


def put(name: str, text: str) -> str:
    p = os.path.join(ROOT, name)
    with open(p, "w") as f:
        f.write(text)
    return p


def directories() -> None:
    os.mkdir(ROOT)
    try:
        os.mkdir(ROOT)
    except FileExistsError as e:
        fails("mkdir", e)
    os.makedirs(os.path.join(ROOT, "a", "b", "c"))
    os.makedirs(os.path.join(ROOT, "a", "b"), exist_ok=True)
    try:
        os.makedirs(os.path.join(ROOT, "a", "b"))
    except FileExistsError as e:
        fails("makedirs", e)
    put("one.txt", "one\n")
    put("two.txt", "two two\n")
    put("a/three.txt", "3")
    put("a/b/é.txt", "4")
    print(sorted(os.listdir(ROOT)), sorted(os.listdir(Named("a"))))
    for what in ("rmdir", "listdir", "remove", "stat", "chdir", "rename", "scandir"):
        try:
            if what == "rmdir":
                os.rmdir(os.path.join(ROOT, "none"))
            elif what == "listdir":
                os.listdir(os.path.join(ROOT, "none"))
            elif what == "remove":
                os.remove(Named("none"))
            elif what == "stat":
                os.stat(Named("none"))
            elif what == "chdir":
                os.chdir(Named("none"))
            elif what == "scandir":
                os.scandir(Named("none"))
            else:
                os.rename(Named("none"), Named("other"))
        except FileNotFoundError as e:
            fails(what, e)
    try:
        os.rmdir(os.path.join(ROOT, "a"))
    except OSError as e:
        print(e.errno == errno.ENOTEMPTY)
    with os.scandir(ROOT) as entries:
        for entry in sorted(entries, key=lambda e: e.name):
            print(entry, name_of(entry), entry.is_dir(), entry.is_file(), entry.is_symlink(), entry.stat().st_size > 0, os.path.basename(entry.path))


def walking() -> None:
    for top_down in (True, False):
        for here, dirs, files in os.walk(ROOT, topdown=top_down):
            dirs.sort()
            print(top_down, os.path.relpath(here, ROOT).replace(os.sep, "/"), dirs, sorted(files))
    for here, dirs, _ in os.walk(ROOT):
        print(os.path.basename(here), len(dirs))
        dirs.clear()
    print(list(os.walk(os.path.join(ROOT, "none"))))
    os.walk(ROOT)
    for place in os.walk(os.path.join(ROOT, "none"), onerror=lambda e: fails("walk", e)):
        print("not here", place)


def files() -> None:
    p = put("size.txt", "12345")
    st = os.stat(p)
    print(st.st_size, stat.S_ISREG(st.st_mode), stat.S_ISDIR(os.stat(ROOT).st_mode), stat.filemode(st.st_mode)[:4], st.st_nlink)
    print(st.st_mtime == st.st_mtime_ns // 10**9 + 1e-9 * (st.st_mtime_ns % 10**9), os.path.getsize(p), os.path.getmtime(p) == st.st_mtime)
    os.utime(p, (1000000000.0, 1234567890.5))
    print(os.stat(p).st_mtime, os.path.getmtime(p), os.stat(p).st_atime)
    os.utime(p, ns=(5 * 10**17, 1234567890123000000))
    print(os.stat(p).st_mtime_ns, os.stat(p).st_mtime)
    print(os.stat(p) == os.lstat(p), os.stat(p) == os.stat(ROOT), len({os.stat(p), os.lstat(p)}))
    os.rename(p, Named("moved.txt"))
    print(os.path.exists(p), os.path.isfile(Named("moved.txt")), os.access(Named("moved.txt"), os.R_OK), os.access(p, os.F_OK))
    os.replace(Named("moved.txt"), Named("one.txt"))
    with open(Named("one.txt")) as f:
        print(f.read(), f.fileno() == os.fstat(f.fileno()).st_size)
    os.link(Named("one.txt"), Named("hard.txt"))
    print(os.path.samefile(Named("one.txt"), Named("hard.txt")), os.stat(Named("hard.txt")).st_nlink)
    try:
        os.link(Named("none"), Named("x"))
    except FileNotFoundError as e:
        fails("link", e)
    os.chmod(Named("hard.txt"), stat.S_IREAD)
    print(stat.S_IMODE(os.stat(Named("hard.txt")).st_mode) & 0o222)
    os.chmod(Named("hard.txt"), 0o644)
    os.unlink(Named("hard.txt"))


def descriptors() -> None:
    r, w = os.pipe()
    print(os.write(w, b"through"), os.read(r, 4), os.read(r, 100), os.isatty(r))
    os.close(w)
    print(os.read(r, 10))
    os.close(r)
    try:
        os.close(r)
    except OSError as e:
        print(e.errno == errno.EBADF, e)
    with open(Named("fd.bin"), "wb") as f:
        fd = f.fileno()
        os.write(fd, b"0123456789")
        print(os.lseek(fd, 0, os.SEEK_CUR), os.lseek(fd, 2, os.SEEK_SET))
        os.ftruncate(fd, 5)
        os.fsync(fd)
        with open(os.dup(fd), "wb") as g:
            print(g.fileno() != fd, g.write(b"AB"))
    with open(Named("fd.bin"), "rb") as h:
        print(h.read())


def environment() -> None:
    os.environ["SNAKEHEAD_TEST"] = "valué"
    print(os.environ["SNAKEHEAD_TEST"], os.getenv("SNAKEHEAD_TEST"), "SNAKEHEAD_TEST" in os.environ, os.environ.get("SNAKEHEAD_NONE"))
    print(os.getenv("SNAKEHEAD_NONE", "default"), os.path.expandvars("$SNAKEHEAD_TEST/${SNAKEHEAD_TEST}x/$SNAKEHEAD_NONE/$"))
    print(os.environ.pop("SNAKEHEAD_TEST"), "SNAKEHEAD_TEST" in os.environ, os.environ.setdefault("SNAKEHEAD_TWO", "2"))
    del os.environ["SNAKEHEAD_TWO"]
    try:
        print(os.environ["SNAKEHEAD_TWO"])
    except KeyError as e:
        print("KeyError", e)
    print(len(os.environ) > 0, all(isinstance(k, str) for k in os.environ), os.getpid() > 0, os.getppid() > 0)


def name_of(entry: os.DirEntry[str]) -> str:
    return entry.name


def main() -> None:
    os.makedirs("build", exist_ok=True)
    clear(ROOT)
    directories()
    walking()
    files()
    descriptors()
    environment()
    here = os.getcwd()
    os.chdir(ROOT)
    print(os.path.basename(os.getcwd()), os.path.exists("one.txt"))
    os.chdir(here)
    print(len(os.urandom(300)), os.strerror(errno.ENOENT), os.cpu_count() is not None, os.name in ("posix", "nt"), len(os.linesep))
    print(repr(os.fspath(Named("x")).replace(os.sep, "/")), os.curdir, os.pardir, os.extsep)
    clear(ROOT)
    print(os.path.exists(ROOT))


main()
