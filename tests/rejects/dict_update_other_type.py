# error: 7:14: expected dict[str, int], got dict[str, str]
"""d.update(other) with another dict's types."""

def main() -> None:
    d: dict[str, int] = {"a": 1}
    e: dict[str, str] = {"b": "x"}
    d.update(e)
    print(d)


if __name__ == "__main__":
    main()
