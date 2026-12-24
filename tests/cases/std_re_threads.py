"""re from several threads: a shared pattern, and patterns compiled at once into the module's cache."""

import re
from threading import Thread

NUM = re.compile(r"(\d+)-(\w+)")


def work(n: int, out: list[str]) -> None:
    for i in range(400):
        m = NUM.search(f"xx {i}-ab{n} yy")
        if m and i % 100 == n:
            out.append(m.group(1) + m.group(2))
        p = re.compile("a{%d}b" % (i % 50))
        if not p.match("a" * (i % 50) + "b"):
            out.append("bad")
        if re.sub(r"\d", "#", f"k{i}") != "k" + "#" * len(str(i)):
            out.append("bad sub")


def main() -> None:
    outs: list[list[str]] = [[] for _ in range(6)]
    ts = [Thread(target=work, args=(n, outs[n])) for n in range(6)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(outs)


if __name__ == "__main__":
    main()
