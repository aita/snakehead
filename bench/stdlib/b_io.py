# SPDX-License-Identifier: MIT
import io
import os
import os.path
import shutil
import tempfile

from harness import run

DIR = tempfile.mkdtemp()
NAME = os.path.join(DIR, "text.txt")
LINES = [f"line number {i} of the file\n" for i in range(2000)]


def write_lines(n: int) -> int:
    for _ in range(n):
        with open(NAME, "w") as f:
            for line in LINES:
                f.write(line)
    return os.path.getsize(NAME)


def read_lines(n: int) -> int:
    t = 0
    for _ in range(n):
        with open(NAME) as f:
            for line in f:
                t += len(line)
    return t


def read_all(n: int) -> int:
    t = 0
    for _ in range(n):
        with open(NAME, encoding="utf-8") as f:
            t += len(f.read())
    return t


def read_binary(n: int) -> int:
    t = 0
    for _ in range(n):
        with open(NAME, "rb") as f:
            while chunk := f.read(4096):
                t += len(chunk)
    return t


def readline(n: int) -> int:
    t = 0
    for _ in range(n):
        with open(NAME) as f:
            while line := f.readline():
                t += len(line)
    return t


def write_binary(n: int) -> int:
    data = b"0123456789" * 10
    for _ in range(n):
        with open(NAME + "b", "wb") as f:
            for _ in range(1000):
                f.write(data)
    return os.path.getsize(NAME + "b")


def stringio(n: int) -> int:
    t = 0
    for _ in range(n):
        s = io.StringIO()
        for line in LINES:
            s.write(line)
        t += len(s.getvalue())
    return t


def stringio_read(n: int) -> int:
    t = 0
    text = "".join(LINES)
    for _ in range(n):
        for line in io.StringIO(text):
            t += len(line)
    return t


def bytesio(n: int) -> int:
    t = 0
    for _ in range(n):
        b = io.BytesIO()
        for _ in range(1000):
            b.write(b"0123456789")
        b.seek(0)
        while c := b.read(100):
            t += len(c)
    return t


def path_join(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(os.path.join("/usr/lib", "python3", "site.py"))
    return t


def path_split(n: int) -> int:
    t = 0
    p = "/usr/lib/python3/site.py"
    for i in range(n):
        t += len(os.path.dirname(p)) + len(os.path.basename(p)) + len(os.path.splitext(p)[1])
    return t


def path_norm(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(os.path.normpath("/usr/lib/../lib64/./python3//x"))
    return t


def path_rel(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(os.path.relpath("/usr/lib/python3/x", "/usr/share"))
    return t


def path_exists(n: int) -> int:
    t = 0
    for i in range(n):
        if os.path.exists(NAME) and os.path.isfile(NAME):
            t += 1
    return t


def listdir(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(os.listdir(DIR + "/d"))
    return t


def walk(n: int) -> int:
    t = 0
    for i in range(n):
        for root, dirs, files in os.walk(DIR):
            t += len(files)
    return t


def scandir(n: int) -> int:
    t = 0
    for i in range(n):
        with os.scandir(DIR + "/d") as it:
            for e in it:
                if e.is_file():
                    t += 1
    return t


write_lines(1)
write_binary(1)
os.mkdir(DIR + "/d")
for k in range(100):
    with open(f"{DIR}/d/f{k}", "w") as made:
        made.write("x")
run("file write /line", write_lines, 2000)
run("file for line /line", read_lines, 2000)
run("file read() 60KB", read_all)
run("file readline /line", readline, 2000)
run("file rb read(4096) 60KB", read_binary)
run("file wb write(100) /write", write_binary, 1000)
run("StringIO.write /line", stringio, 2000)
run("StringIO for line /line", stringio_read, 2000)
run("BytesIO write+read", bytesio, 1000)
run("os.path.join", path_join)
run("os.path dir/base/splitext", path_split)
run("os.path.normpath", path_norm)
run("os.path.relpath", path_rel)
run("os.path.exists+isfile", path_exists)
run("os.listdir 100", listdir)
run("os.walk 102", walk)
run("os.scandir 100", scandir)
shutil.rmtree(DIR)
