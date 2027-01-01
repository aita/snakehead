# Tutorial: from a script to a release build

A small expense report, from one file to a program you can give away. Read
[Getting started](getting-started.md) first: `snakehead` below is the compiler you built.

## 1. A script

Save this as `expenses.py`:

<!-- from: examples/expenses.py -->
```python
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
```

Run it. Arguments for the program go after `--`:

```bash
snakehead run expenses.py -- food travel
```

<!-- from: examples/expenses.out -->
```
food       15.50
travel     64.80
```

`python expenses.py food travel` prints the same. The program runs on the register VM;
`snakehead run --native expenses.py -- food travel` compiles it to C++ first.

## 2. Several files

Split a program into modules as you would for CPython. Put these two in a directory of their own.

`ledger.py`:

<!-- from: examples/tutorial/ledger.py -->
```python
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
```

`main.py`:

<!-- from: examples/tutorial/main.py -->
```python
import sys

from ledger import parse, totals

DATA = """\
coffee,food,450
train,travel,1280
lunch,food,1100
"""


def report(text: str) -> None:
    for category, cents in sorted(totals(parse(text)).items()):
        print(f"{category:8}{cents / 100:8.2f}")


def main() -> None:
    report(DATA)
    try:
        report("tea,food")
    except ValueError as error:
        print("bad input:", error, file=sys.stderr)
        print("bad input, skipped")


if __name__ == "__main__":
    main()
```

Give the compiler the first module; it finds the others:

```bash
snakehead run main.py
```

<!-- from: examples/tutorial.out -->
```
food       15.50
travel     12.80
bad input, skipped
```

The line `bad input: line 1: expected name,category,cents` goes to stderr. Packages, relative imports and
directories outside the program are in [Programs of several modules](modules.md).

## 3. When it goes wrong

An exception that nothing catches ends the program with a traceback, as in CPython:

<!-- from: examples/traceback_demo.py -->
```python
def price(prices: dict[str, int], name: str) -> int:
    return prices[name]


def main() -> None:
    prices = {"tea": 300}
    print(price(prices, "tea"))
    print(price(prices, "coffee"))


main()
```

<!-- from: examples/traceback_demo.trace -->
```
Traceback (most recent call last):
  File "traceback_demo.py", line 11, in <module>
    main()
  File "traceback_demo.py", line 8, in main
    print(price(prices, "coffee"))
  File "traceback_demo.py", line 2, in price
    return prices[name]
KeyError: 'coffee'
```

A release build prints the same. More in [Debugging](debugging.md).

Other mistakes are found before the program runs. `snakehead check main.py` reports a wrong type or a
construct Snakehead does not support, at its line. See [Common errors](errors.md).

## 4. Types

The programs above have hints. Without them Snakehead infers the types. Save this as `no_hints.py`:

<!-- from: examples/no_hints.py -->
```python
def total(prices):
    result = 0
    for price in prices:
        result += price
    return result


def label(value):
    if value > 100:
        return "large"
    return "small"


amount = total([30, 50, 40])
print(amount, label(amount))
```

`annotate` writes the types into your source:

```bash
snakehead annotate --diff no_hints.py     # show the change
snakehead annotate no_hints.py            # make it
```

[Programs without type hints](no-hints.md) says what happens when no type can be found.

## 5. The release build

`run` and `build` make the `dev` profile: quick to build, not optimised. For the program you give to
someone, or time, add `--release`:

```bash
snakehead build main.py --release
```

It prints the program's path, `build/<compiler>-linux-release/main.exe` on Linux.

What to give with it (there is a licence file that must go along), what the other computer needs, a single
file for the register VM, WebAssembly and `.AppImage` are in [Packaging and platforms](packaging.md).
