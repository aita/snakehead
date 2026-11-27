# expect: TypeError: field 'counts' of 'Tally' whose type reflection reads by name from step 2 on
# expect-line: 19
"""4.3: a field of a kind step 1 does not read by name (a list[int]: boxing it as Any would
need list[Any]) is listed by fields(), and reading it by name faults (a fault, not an omission:
P2)."""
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
