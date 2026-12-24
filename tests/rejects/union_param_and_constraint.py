# error: 5:30: S in a union with str: for S = str it is str, a union of fewer members, which is not supported yet
# (what isinstance would tell depends on what S stands for)


def size[S: (str, bytes)](x: S | str) -> int:
    return len(x)


print(size("a"))
