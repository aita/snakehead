# SPDX-License-Identifier: MIT
"""A pattern is made ready for the engine by its first match: what it says of itself before, each function as the first one, and
threads that match at once with one that none has used."""
import re
import threading
from re import Pattern


def first_uses() -> None:
    text = "ab12 cd345, x9"
    print(re.compile(r"(?P<w>[a-z]+)(\d+)").match(text), re.compile(r"\w+").fullmatch(text), re.compile(r"\d{3}").search(text))
    print(re.compile(r"[a-c]+|\d").findall(text), [m.span() for m in re.compile(r"(?i)[A-Z]\d").finditer(text)])
    print(re.compile(r"\W+").split(text), re.compile(r"(\d)(\d)").sub(r"\2\1", text), re.compile(r"\d").subn("#", text, 2))
    print(re.compile(rb"[\x80-\xff]+").findall(b"a\xe9\xffb"), re.compile("[\u4e00-\u9fff]+").findall("a\u4e2d\u6587b"))


p = re.compile(r"(?P<w>[a-z]+)(?P<n>\d+)?", re.IGNORECASE)
print(p.pattern, p.flags, p.groups, dict(p.groupindex), p)
first_uses()
print(p.match("Ab1"), p.groups)

def look(fresh: Pattern[str], text: str, found: list[str], lock: threading.Lock) -> None:
    m = fresh.search(text)
    with lock:
        found.append(m.group(1) + m.group(2) if m is not None else "none")


for turn in range(20):
    fresh = re.compile(r"([a-f]+)(\d+)-%d" % turn)
    found: list[str] = []
    lock = threading.Lock()
    threads = [threading.Thread(target=look, args=(fresh, ".. abc123-%d" % turn, found, lock)) for _ in range(4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    if found != ["abc123"] * 4:
        print("other:", found)
print("done")
