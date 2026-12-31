# strs that grow in place in loops (docs/design/bytecode-opt.md, 8): nobody who holds one sees it change
def kept(n: int) -> list[str]:
    s = ""
    out: list[str] = []
    for i in range(n):
        s += "ab"
        out.append(s)
        s += "c"
    return out


def twice(n: int) -> tuple[str, str]:
    s = "x"
    t = s
    for i in range(n):
        if i % 3 == 0:
            t = s
        s += s
        t += s[-2:] + t[:1]
    return s, t


def fails(i: int) -> str:
    if i == 3:
        raise ValueError(str(i))
    return "."


def seen_in_a_handler(n: int) -> str:
    s = ""
    log = ""
    for i in range(n):
        try:
            s = s + str(i) + fails(i)
        except ValueError as e:
            log = s + "|" + str(e)
    return s + log


def keys(n: int) -> dict[str, int]:
    s = ""
    d: dict[str, int] = {}
    for i in range(n):
        s += "k"
        d[s] = i
        if s in d and s + "k" not in d:
            s += "é"
    return d


def looked_at(n: int) -> str:
    s = ""
    for i in range(n):
        s += "日本"[i % 2]
        if s.endswith("本") and s.find("x") < 0 and len(s) % 5 == 0:
            s = s + "[" + s[len(s) // 2] + "]"
        print(s[-3:], len(s), end=" ")
    print()
    return s


def argument(s: str, n: int) -> str:
    for i in range(n):
        s += "!"
    return s


print(kept(4))
print(twice(6))
print(seen_in_a_handler(6))
print(keys(4))
print(looked_at(23))
word = "word"
print(argument(word, 3), argument(word, 2), word)
print(len(argument("", 50000)))
