# error: 6:11: get() with one argument of a dict whose values are int | str is not supported yet
"""d.get(k) of a union value type: None could not be told from a member."""

def main() -> None:
    d: dict[str, int | str] = {"a": 1}
    print(d.get("a"))


if __name__ == "__main__":
    main()
