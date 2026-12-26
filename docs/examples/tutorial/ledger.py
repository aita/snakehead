from dataclasses import dataclass


@dataclass
class Expense:
    name: str
    category: str
    cents: int


def parse(text: str) -> list[Expense]:
    expenses: list[Expense] = []
    for number, line in enumerate(text.splitlines(), start=1):
        parts = line.split(",")
        if len(parts) != 3:
            raise ValueError(f"line {number}: expected name,category,cents")
        name, category, cents = parts
        expenses.append(Expense(name, category, int(cents)))
    return expenses


def totals(expenses: list[Expense]) -> dict[str, int]:
    found: dict[str, int] = {}
    for e in expenses:
        found[e.category] = found.get(e.category, 0) + e.cents
    return found
