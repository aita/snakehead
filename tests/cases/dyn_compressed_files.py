# snakehead: mode=python
"""The files of gzip, bz2, lzma and compression.zstd in dynamic code: a file or a mode held as an Any, and
their open() as a value"""
import bz2
import gzip
import io
import lzma
import os
import tempfile
from compression import zstd


def attempt(what, call):
    try:
        print(what, call())
    except (ValueError, OSError) as e:
        print(what, type(e).__name__, e)


def main():
    files = [io.BytesIO(bz2.compress(b"a\nb\n")), io.BytesIO()]
    print(bz2.BZ2File(files[0]).read())
    files[0].seek(0)
    print(bz2.open(files[0]).readlines())
    files[0].seek(0)
    print(bz2.open(files[0], "rt").readlines())
    for mode in ("rb", "rt"):
        files[0].seek(0)
        print(mode, bz2.open(files[0], mode).read())

    with tempfile.TemporaryDirectory() as folder:
        path = os.path.join(folder, "x")
        for open_ in (gzip.open, bz2.open, lzma.open):
            with open_(path, "wt", encoding="latin-1") as f:   # (compresslevel is left out: encoding still counts)
                f.write("\xe9\n")
            with open_(path) as f:
                print(f.read())
            with open_(path, "rt", encoding="latin-1") as f:
                print(f.read() == "\xe9\n")
            attempt("encoding", lambda: open_(path, "rb", encoding="utf-8"))
            attempt("newline", lambda: open_(path, "rb", newline=""))
            attempt("mode", lambda: open_(path, "wbt"))

        for mode in ("wt", "at", "rt"):   # (zstd.open() by its name: its options are no value of dynamic code)
            with zstd.open(path, mode, encoding="latin-1") as f:
                if mode == "rt":
                    print(f.read() == "\xe9\n" * 2)
                else:
                    f.write("\xe9\n")
        attempt("encoding", lambda: zstd.open(path, "rb", encoding="utf-8"))

        for name in (path, None):
            with gzip.GzipFile(name, "wb", fileobj=files[1]) as f:
                f.write(b"z" * 100)
        print(gzip.decompress(files[1].getvalue()) == b"z" * 200)


main()
