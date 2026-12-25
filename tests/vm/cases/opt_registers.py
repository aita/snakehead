# A function near the VM's 256 registers as it is written is left so (compiler/ocaml/src/opt/opt.ml)


def many(xs: list[int], ss: list[str]) -> int:
    t = 0
    for i in range(3):
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
    return t


def few(xs: list[int], ss: list[str]) -> int:
    t = 0
    for i in range(3):
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
        t += min([x + i for x in xs]) + max([len(s) * i for s in ss], default=0)
    return t


print(many([3, 1, 2], ["a", "bcd"]), few([3, 1, 2], ["a", "bcd"]))
