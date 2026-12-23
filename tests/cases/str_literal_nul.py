"""A NUL in a literal: in an f-string, an append, print(), an error, a key."""


def f(s: str) -> None:
    print(
        len(f"\0{s}"),
        len(f"{s}\0b{s}\0"),
        len("a\0b"),
        len("a\0b" + s),
        "a\0b" == "a" + s[1:],
        repr(f"x\0{s}y"),
    )
    print(f"a\0b{s}")


f("x")


def g(s: str) -> str:
    out = ""
    for i in range(3):
        out += "\0"
        out += f"a\0{s}"
        out += "x\0y" + s
    return out


print(len(g("k")), repr(g("k")))
print("p\0q", 1, sep="\0", end="\0\n")
try:
    raise ValueError("a\0b")
except ValueError as e:
    print(len(str(e)))
try:
    raise ValueError(f"a\0b{len('x')}")
except ValueError as e:
    print(len(str(e)))
d = {"a\0b": 1, "a": 2}
print(
    len(d),
    d["a\0b"],
    "a\0b".split("\0"),
    "\0".join(["x", "y"]) == "x\0y",
    "\0" in "a\0b",
    "a\0b".replace("\0", "-"),
    "%s\0%d" % ("z", 3) == "z\03",
    "{}\0{}".format(1, 2) == "1\02",
)
