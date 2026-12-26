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
