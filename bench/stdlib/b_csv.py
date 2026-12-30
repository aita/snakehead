# SPDX-License-Identifier: MIT
import csv
import io

from harness import run

ROWS = [[str(i), f"name {i}", "a,b" if i % 5 == 0 else "plain", str(i * 1.5)] for i in range(500)]
TEXT = "".join(",".join('"' + c + '"' if "," in c else c for c in r) + "\r\n" for r in ROWS)
PLAIN = "".join(",".join([r[0], r[1], r[3]]) + "\n" for r in ROWS)


def reader(n: int) -> int:
    t = 0
    for _ in range(n):
        for row in csv.reader(io.StringIO(TEXT)):
            t += len(row)
    return t


def reader_lines(n: int) -> int:
    t = 0
    lines = PLAIN.splitlines()
    for _ in range(n):
        for row in csv.reader(lines):
            t += len(row[1])
    return t


def writer(n: int) -> int:
    t = 0
    for _ in range(n):
        out = io.StringIO()
        w = csv.writer(out)
        for row in ROWS:
            w.writerow(row)
        t += len(out.getvalue())
    return t


def dict_reader(n: int) -> int:
    t = 0
    for _ in range(n):
        for row in csv.DictReader(io.StringIO("a,b,c,d\r\n" + TEXT)):
            t += len(row["b"])
    return t


def dict_writer(n: int) -> int:
    t = 0
    rows = [{"a": r[0], "b": r[1], "c": r[2]} for r in ROWS]
    for _ in range(n):
        out = io.StringIO()
        w = csv.DictWriter(out, fieldnames=["a", "b", "c"])
        w.writeheader()
        for row in rows:
            w.writerow(row)
        t += len(out.getvalue())
    return t


run("csv.reader /row", reader, 500)
run("csv.reader(lines) /row", reader_lines, 500)
run("csv.writer /row", writer, 500)
run("csv.DictReader /row", dict_reader, 500)
run("csv.DictWriter /row", dict_writer, 500)
