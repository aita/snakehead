# SPDX-License-Identifier: MIT
# A format spec made when the program runs: every part with every type, what it gives or CPython's
# message for what is wrong first. (The last line: a sum over all of them.)
def one(k: int, spec: str) -> str:
    try:
        if k == 0:
            return f"{65:{spec}}"
        if k == 1:
            return f"{1.5:{spec}}"
        if k == 2:
            return f"{'ab':{spec}}"
        return f"{True:{spec}}"
    except ValueError as e:
        return str(e)
    except OverflowError as e:
        return str(e)


def mix(h: int, r: str) -> int:
    return (h * 31 + sum([ord(c) * (j + 1) for j, c in enumerate(r)])) & 0xFFFFFFFF


def main() -> None:
    for spec in [",s", "+,", " ", "#_", "z.3", "._", ".,_", ",_", ",.3y", "é", "\t", ".3,n", "c,", "+c"]:
        print(spec, [one(k, spec) for k in range(4)])
    n = 0
    h1 = 0
    for a in ["", "="]:
        for s in ["", "+", " "]:
            for z in ["", "z"]:
                for h in ["", "#"]:
                    for w in ["", "07"]:
                        for g in ["", ",", "_", ",,", "_,", ",_"]:
                            for p in ["", ".3", ".", "._"]:
                                for t in ["", "d", "x", "c", "n", "s", "f", "%", "y", "ss", "é"]:
                                    for k in range(4):
                                        r = one(k, a + s + z + h + w + g + p + t)
                                        n += 1
                                        h1 = mix(h1, r)
    print(n, h1)


main()
