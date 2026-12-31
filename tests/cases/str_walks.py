# SPDX-License-Identifier: MIT
"""str past ascii read by place (s[i], ord(s[i]), slices, around the lengths that keep offsets), walked by
`for c in s` (no list of the characters; memory_test has a loop whose body makes nothing), and lists
made by [] and displays then grown, sliced and sorted."""
from __future__ import annotations

def places() -> None:
    unit = "ab€é漢😀z\ud800q "
    for n in [0, 1, 2, 15, 16, 17, 31, 32, 33, 47, 48, 49, 63, 64, 65, 127, 128, 129, 1000, 4097]:
        s = (unit * (n // len(unit) + 1))[:n]
        h = 0
        for i in range(n - 1, -1, -7):
            h = (h * 31 + ord(s[i])) % 1000003
        for i in range(-n, n):
            h = (h * 31 + ord(s[i])) % 1000003
            if s[i] == "漢":
                h += 1
        for a in range(0, n + 1, max(1, n // 40)):
            for d in [0, 1, 7, 15, 16, 17, 40, 2000]:
                part = s[a:a + d]
                h = (h * 31 + len(part) + sum(ord(c) for c in part)) % 1000003
                h = (h + len(s[a:a + d:1]) + len(s[a:a + d:3])) % 1000003
        for c in s:
            h = (h * 31 + ord(c)) % 1000003
        for k, c in enumerate(s):
            h = (h + k * ord(c)) % 1000003
        t = s
        for c in t:
            if len(t) < 3 * n:
                t += c
        h = (h * 31 + len(t)) % 1000003
        u = "".join([s, "é"])
        for c in u:
            u += "x"
        h = (h * 31 + len(u)) % 1000003
        last = ""
        for c in s + "漢":
            last = c
        print(n, h, last, len([c for c in s if c != "a"]), sum(1 for c in s if c == "€"))
        try:
            print(ord(s[n]))
        except IndexError as e:
            print(e)
        try:
            print(ord(s[-n - 1]))
        except IndexError as e:
            print(e)


def pieces(a: str, b: str) -> str:
    last = ""
    for c in a + b:
        last = c
    return last


def spin(s: str) -> str:
    last = ""
    for _ in range(300):
        for c in s:
            last = c
    return last


def grows(n: int) -> int:
    s = "é"
    for i in range(n):
        s += "漢"
        for c in s:
            if c == "é":
                s += c
                break
    return len(s)


def walked() -> None:
    print(pieces("ab", "漢字"), spin("漢字😀" * 1000), grows(3000))
    total = 0
    for i in range(2000):
        for c in "é" + str(i) + "漢" * 50:
            total += ord(c)
    print(total)


def lists() -> None:
    kept: list[list[int]] = []
    pairs: list[tuple[int, str]] = []
    for i in range(3000):
        xs: list[int] = []
        for k in range(i % 11):
            xs.append(i * k)
        ys = [i, i + 1, i + 2][: i % 4]
        ys.extend(xs)
        ys.insert(0, -i)
        ys.sort(key=lambda v: -v)
        kept.append(ys)
        pairs.append((i, str(i) + "é"))
        one = [str(i)]
        one += [c for c in "漢字"]
        xs[:0] = [1, 2, 3, 4, 5]
        xs.reverse()
        assert len(one) == 3 and len(xs) == 5 + i % 11
    print(sum(sum(ys) for ys in kept), sum(len(p[1]) + p[0] for p in pairs))


places()
walked()
lists()
