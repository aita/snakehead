# expect: field 'counts' of 'Tally' is of a type reflection does not read by name yet (reflection's step 2)
# expect-line: 19
"""SPEC.md 4.3 row 18: a field of a kind step 1 does not read by name (a list[int]: boxing it
as Any would need list[Any]) is listed by fields(), and reading it by name is the fatal error
"a value the subset cannot represent" until step 2 (not an omission: P2)."""
from dataclasses import dataclass, field

from snakehead import reflect


@dataclass
class Tally:
    counts: list[int] = field(default_factory=list)


def main() -> None:
    t = Tally()
    print([f.name for f in reflect.fields(t)])
    v = getattr(t, ["counts"][0])
    print(v is None)


if __name__ == "__main__":
    main()
