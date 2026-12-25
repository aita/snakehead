"""str literals in every place one may be: values, defaults, keys, operands, a NUL alone, a long text that
is not all ASCII (snakehead/check.hpp, SNK_STR)."""
from dataclasses import dataclass, field


@dataclass
class P:
    name: str = "noname"
    tags: list[str] = field(default_factory=lambda: ["a", "bc"])


NAMES: list[str] = ["one", "two", "three"]
LONG = "é" * 3 + "日本語のテキスト、長い文字列。" + "0123456789ééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééxyz日本"
GREETING = "日本ééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééxyz日本"


def pick(b: bool) -> str:
    return "yes" if b else "no!"


def opt(b: bool) -> str | None:
    return "some" if b else None


def d(s: str = "default", t: str = "") -> str:
    return s + "|" + t


def main() -> None:
    p = P()
    print(p, P("x"), p.name == "noname", "noname" == p.name, "a" == "a", "ab" < "ac", p.name < "zz")
    print(LONG[5], LONG[90], LONG[-3], len(LONG), GREETING[100], GREETING[140:], GREETING[65], GREETING[64])
    print(pick(True), pick(False), opt(True), opt(False), opt(True) == "some", opt(False) == "some")
    print(d(), d("q"), d("é", "\0x"), len("a\0b"), len("\0"), "\0x"[0] == "\0", "a\0b" == "a\0b", "a" + "bc", "ab" * 3, 2 * "é")
    s = "start"
    for i in range(3):
        s += "x"
        s += "é" if i == 1 else "end"
    print(s, "abc"[1], "abc"[1:], "a,b".split(","), "-".join(["x", "y"]), "b" in "abc", "é" in s)
    m = {"k": "v", "k2": "v2"}
    m["k3"] = "v3"
    print(m["k"], m.get("zz", "none"), "k" in m, m, {"a", "a"}, ("t", 1, "u"))
    u: str | int = "union"
    print(u, u == "union", f"{'lit'}{s!r:>30}{'é':*^5}")
    x: str = ""
    print(repr(x), x == "", x or "empty", x and "full")
    r = "same"
    q = "same"
    print(hash(r) == hash("same"), hash("same") == hash("sa" + "me"), [w for w in NAMES if w != "two"])
    match r:
        case "other":
            print("no")
        case "same" | "x":
            print("matched")
        case _:
            print("no")
    print("a" < "b" < "c", "b" == r[0:1] == "s", "s" == r[0] == "s")
    try:
        raise ValueError("text")
    except ValueError as e:
        print(e, str(e) == "text")
    assert r == "same", "message"


if __name__ == "__main__":
    main()
