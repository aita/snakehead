"""tempfile, against CPython's: the names, the files that remove themselves, directories."""

import os
import tempfile

ROOT = "build/std_tempfile.tmp"


def shown(path: str) -> tuple[bool, int, bool, bool]:
    name = os.path.basename(path)
    return os.path.isabs(path), len(name), name.startswith("tmp"), os.path.exists(path)


def main() -> None:
    os.makedirs(ROOT, exist_ok=True)
    print(os.path.isdir(tempfile.gettempdir()), tempfile.gettempprefix())
    fd, path = tempfile.mkstemp(dir=ROOT)
    print(shown(path), os.path.dirname(path) == os.path.abspath(ROOT))
    with os.fdopen(fd, "w") as out:
        out.write("text")
    with open(path) as back:
        print(back.read())
    os.unlink(path)
    fd, path = tempfile.mkstemp(".txt", "pre", ROOT)
    os.close(fd)
    print(os.path.basename(path)[:3], path[-4:], len(os.path.basename(path)))
    os.unlink(path)

    with tempfile.NamedTemporaryFile(dir=ROOT) as f:
        name = f.name
        print(shown(name))
        f.write(b"one\ntwo\n")
        f.seek(0)
        print(f.read(), f.tell())
        f.seek(0)
        for line in f:
            print(line)
    print(os.path.exists(name), f.closed)
    with tempfile.NamedTemporaryFile("w+", suffix=".txt", dir=ROOT, encoding="utf-8") as t:
        print("é", file=t)
        t.flush()
        print(os.path.getsize(t.name) - len(os.linesep), t.name.endswith(".txt"))
        t.seek(0)
        print(t.readlines())
        name = t.name
    print(os.path.exists(name))
    with tempfile.NamedTemporaryFile("w", dir=ROOT) as only:
        with tempfile.NamedTemporaryFile("wb", dir=ROOT) as bytes_only:
            print(only.readable(), only.writable(), bytes_only.readable())
            try:
                only.read()
            except OSError as e:
                print(type(e).__name__, e)
            try:
                bytes_only.read()
            except OSError as e:
                print(type(e).__name__, e)
    try:
        tempfile.NamedTemporaryFile("w", dir=ROOT, encoding="bogus")
    except LookupError as e:
        print(e, os.listdir(ROOT))
    kept = tempfile.NamedTemporaryFile("w", dir=ROOT, delete=False)
    kept.write("kept")
    kept.close()
    print(os.path.getsize(kept.name))
    os.unlink(kept.name)
    late = tempfile.NamedTemporaryFile(dir=ROOT, delete_on_close=False)
    with late:
        late.write(b"x")
        late.close()
        print(os.path.exists(late.name))
    print(os.path.exists(late.name))
    closed = tempfile.NamedTemporaryFile(dir=ROOT)
    closed.close()
    closed.close()
    print(os.path.exists(closed.name))

    with tempfile.TemporaryFile() as g:
        g.write(b"bytes")
        g.seek(1)
        print(g.read())
    with tempfile.TemporaryFile("w+", dir=ROOT) as h:
        h.write("text")
        h.seek(0)
        print(h.read())

    with tempfile.TemporaryDirectory(prefix="d-", dir=ROOT) as d:
        print(os.path.basename(d)[:2], os.path.isdir(d))
        os.makedirs(d + "/a/b")
        with open(d + "/a/b/c", "w") as out:
            out.write("x")
    print(os.path.exists(d))
    td = tempfile.TemporaryDirectory(dir=ROOT)
    td.cleanup()
    td.cleanup()
    print(os.path.exists(td.name))
    stay = tempfile.TemporaryDirectory(dir=ROOT, delete=False)
    with stay as d:
        pass
    print(os.path.isdir(d))
    stay.cleanup()
    print(os.path.isdir(d), len(tempfile.mktemp(dir="x")))
    try:
        tempfile.mkdtemp(dir=ROOT + "/none")
    except FileNotFoundError as e:
        print(e.errno)
    print(os.listdir(ROOT))
    os.rmdir(ROOT)


main()
