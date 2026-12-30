# SPDX-License-Identifier: MIT
from harness import run

WORDS = ["alpha", "beta", "gamma", "delta"] * 25
LINE = " ".join(WORDS)
CSVISH = ",".join(WORDS)
TEXT = "\n".join([LINE] * 20)
RAW = TEXT.encode()
# Several texts, one after another: what is asked of one text alone is done once by a JIT.
LINES4 = [LINE + str(i) for i in range(4)]
TEXTS = [TEXT + str(i) for i in range(4)]
RAWS = [t.encode() for t in TEXTS]
PADDED = [f"  Hello World {i}\n" for i in range(4)]
PAIRS = [f"key{i}=value" for i in range(4)]


def split_ws(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(LINES4[i % 4].split())
    return t


def split_sep(n: int) -> int:
    t = 0
    for _ in range(n):
        t += len(CSVISH.split(","))
    return t


def join(n: int) -> int:
    t = 0
    for _ in range(n):
        t += len(", ".join(WORDS))
    return t


def replace(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(LINES4[i % 4].replace("gamma", "x"))
    return t


def find(n: int) -> int:
    t = 0
    for i in range(n):
        t += TEXTS[i % 4].find("omega") + TEXTS[i % 4].count("delta")
    return t


def strip_lower(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(PADDED[i % 4].strip().lower())
    return t


def upper_long(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(TEXTS[i % 4].upper())
    return t


def starts(n: int) -> int:
    t = 0
    for i in range(n):
        w = WORDS[i % 100]
        if w.startswith("al") or w.endswith("ta"):
            t += 1
    return t


def fstring(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(f"item {i}: {i * 0.5:.2f} {'x':>5}")
    return t


def percent(n: int) -> int:
    t = 0
    for i in range(n):
        t += len("%s-%05d-%.3f" % ("ab", i, i / 7))
    return t


def format_method(n: int) -> int:
    t = 0
    for i in range(n):
        t += len("{:>8} {name}".format(i, name="q"))
    return t


def splitlines(n: int) -> int:
    t = 0
    for _ in range(n):
        t += len(TEXT.splitlines())
    return t


def partition(n: int) -> int:
    t = 0
    for i in range(n):
        a, b, c = PAIRS[i % 4].partition("=")
        t += len(a) + len(c)
    return t


def isdigit(n: int) -> int:
    t = 0
    for i in range(n):
        if "12345".isdigit() and not WORDS[i % 100].isnumeric():
            t += 1
    return t


def parse(n: int) -> int:
    t = 0
    for i in range(n):
        t += int("12345") + int(float("3.25"))
    return t


def to_str(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(str(i)) + len(repr(i * 0.1))
    return t


def translate(n: int) -> int:
    table = str.maketrans("aeiou", "AEIOU", "l")
    t = 0
    for _ in range(n):
        t += len(LINE.translate(table))
    return t


def chars(n: int) -> int:
    t = 0
    for _ in range(n):
        for c in LINE:
            if c == "a":
                t += 1
    return t


def concat(n: int) -> int:
    t = 0
    for _ in range(n):
        s = ""
        for w in WORDS:
            s += w
        t += len(s)
    return t


def zfill_center(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(str(i % 100).zfill(6)) + len("ab".center(9, "*")) + len("ab".ljust(7))
    return t


def encode_decode(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(TEXTS[i % 4].encode().decode())
    return t


def bytes_split(n: int) -> int:
    t = 0
    for _ in range(n):
        t += len(RAW.split(b"\n"))
    return t


def bytes_replace(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(RAWS[i % 4].replace(b"alpha", b"om"))
    return t


def bytes_hex(n: int) -> int:
    t = 0
    for _ in range(n):
        t += len(bytes.fromhex(RAW.hex()))
    return t


def bytes_iter(n: int) -> int:
    t = 0
    for _ in range(n):
        for b in RAW:
            t += b
    return t


def bytearray_append(n: int) -> int:
    b = bytearray()
    for i in range(n):
        b.append(i & 255)
    return len(b)


def bytes_join(n: int) -> int:
    parts = [b"abc", b"defg"] * 50
    t = 0
    for _ in range(n):
        t += len(b"-".join(parts))
    return t


def bytes_translate(n: int) -> int:
    table = bytes(range(256))
    t = 0
    for _ in range(n):
        t += len(RAW.translate(table)) + RAW.find(b"omega")
    return t


run("str.split() 100", split_ws)
run("str.split(',') 100", split_sep)
run("str.join 100", join)
run("str.replace", replace)
run("str.find+count 2KB", find)
run("str.strip.lower", strip_lower)
run("str.upper 11KB", upper_long)
run("str.startswith/endswith", starts)
run("f-string", fstring)
run("str %", percent)
run("str.format", format_method)
run("str.splitlines 20", splitlines)
run("str.partition", partition)
run("str.isdigit", isdigit)
run("int()+float()", parse)
run("str(int)+repr(float)", to_str)
run("str.translate 550", translate)
run("for c in str /char", chars, len(LINE))
run("s += w /item", concat, 100)
run("zfill/center/ljust", zfill_center)
run("encode+decode 11KB", encode_decode)
run("bytes.split 20", bytes_split)
run("bytes.replace 11KB", bytes_replace)
run("bytes.hex+fromhex 11KB", bytes_hex)
run("for b in bytes /byte", bytes_iter, len(RAW))
run("bytearray.append", bytearray_append)
run("bytes.join 100", bytes_join)
run("bytes.translate+find 11KB", bytes_translate)
