import sys
from dataclasses import dataclass


@dataclass
class Expense:
    name: str
    category: str
    cents: int


DATA = """\
coffee,food,450
train,travel,1280
lunch,food,1100
book,study,2400
ticket,travel,5200
"""


def parse(text: str) -> list[Expense]:
    expenses: list[Expense] = []
    for line in text.splitlines():
        name, category, cents = line.split(",")
        expenses.append(Expense(name, category, int(cents)))
    return expenses


def totals(expenses: list[Expense]) -> dict[str, int]:
    found: dict[str, int] = {}
    for e in expenses:
        found[e.category] = found.get(e.category, 0) + e.cents
    return found


def main() -> None:
    wanted = sys.argv[1:]
    found = totals(parse(DATA))
    for category in sorted(found):
        if not wanted or category in wanted:
            print(f"{category:8}{found[category] / 100:8.2f}")


if __name__ == "__main__":
    main()
