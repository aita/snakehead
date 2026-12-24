"""A match bound where it is tested: `if m := re.match(...)`, in a loop's test and a comprehension's."""

import re


def key(line: str) -> str:
    if m := re.match(r"(\w+)=", line):
        return m.group(1)
    return "none"


def words(s: str) -> list[str]:
    p = re.compile(r"\s*(\w+)")
    at = 0
    out: list[str] = []
    while m := p.match(s, at):
        out.append(m[1])
        at = m.end()
    return out


def last(lines: list[str]) -> list[str]:
    return [m[1] for line in lines if (m := re.search(r"(\d)$", line))]


def main() -> None:
    print(key("a=1"), key("="), words("ab c  de"), last(["x1", "y", "z3"]))


if __name__ == "__main__":
    main()
