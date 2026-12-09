"""list.sort(key=f) and sorted(xs, key=f) whose key stops with an operation error (1 // 0, an
IndexError: a fault, which jumps until exceptions step 3) leave the list as it was, as a key's
raise does, and leak nothing; the last one is uncaught.
"""
class E(Exception):
    pass


def k(v: int) -> int:
    if v == 4:
        raise E("x")
    return v


def k2(v: int) -> int:
    return 1 // (v - 4)


def main() -> None:
    ys = [5, 3, 4]
    try:
        ys.sort(key=k)
    except E:
        print("user exc", ys)
    zs = [5, 3, 4]
    try:
        zs.sort(key=k2)
    except ZeroDivisionError:
        print("op exc", zs)
    ws = [5, 3, 4]
    try:
        ws.sort(key=lambda v: [1, 2][v], reverse=True)
    except IndexError:
        print("index exc", ws)
    ss = ["abc", "d", "ef", "g"]
    try:
        ss.sort(key=lambda v: v + str(10 // (len(v) - 2)))
    except ZeroDivisionError:
        print("str keys", ss)
    try:
        print(sorted(zs, key=k2))
    except ZeroDivisionError:
        print("sorted", zs)
    zs.sort(key=lambda v: -v)
    print("after", zs)
    print("ok", sorted([3, 1, 2], key=lambda v: -v))
    n = 0
    for i in range(1000):
        try:
            zs.sort(key=k2)
        except ZeroDivisionError:
            n += 1
    print(n, zs)
    zs.sort(key=k2)


main()
