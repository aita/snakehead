"""str: length and indexes in code points, slices, comparison, concatenation,
repetition, membership, methods, conversions, repr in f-strings."""
from dataclasses import dataclass


@dataclass
class Named:
    name: str
    size: int


def main() -> None:
    s = "héllo, world"
    print(len(s), s[0], s[1], s[-1], s[0:5], s[7:], s[:-6], s[100:])
    print(s == "héllo, world", s < "z", "a" + "b" * 3, 2 * "xy", "world" in s, "x" not in s)
    print(s.startswith("hé"), s.endswith("ld"), s.find("o"), s.find("zz"), s.count("l"))
    print(s.replace("l", "L"), "  pad  ".strip(), "--x--".strip("-"), " a ".lstrip(), " a ".rstrip())
    parts = "a,b,,c".split(",")
    print(parts, "a b  c".split(), "-".join(parts), len(parts))
    print(str(42), str(2.5), str(True), float("1.25") * 2.0, ord("A"), chr(66), repr("it's"))
    print(f"{s!r} {s!s} {Named('box', 3)}")
    t = ""
    if not t:
        print("empty")
    acc = ""
    for part in ["a", "b", "c"]:
        acc += part
    acc *= 2
    tags = {"k": "x"}
    tags["k"] += "y"
    print(acc, tags)
    print(None, str(None), repr(None), f"<{None}>", str([1, 2]), repr(["a"]), str({"k": [1.5]}), repr((1, "b")))
    print("x".split(""))


if __name__ == "__main__":
    main()
