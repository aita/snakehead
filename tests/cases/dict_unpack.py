"""A dict display with ** : each unpacked dict is copied where it stands and the entries
are merged in source order, a later key winning, as CPython's dict display. Unpacking takes a
dict (tests/rejects/dict_unpack_not_dict.py), and a display with ** makes a plain dict, never a
TypedDict (tests/rejects/dict_unpack_typed_dict.py)."""


def main() -> None:
    a: dict[str, int] = {"a": 1, "b": 2}
    b: dict[str, int] = {"b": 20, "c": 30}
    print({**a})
    print({**a, **b})
    print({**a, "b": 9, **b})
    print({"x": 1, **a, "a": 100})
    inferred = {**a, "z": 5}
    print(inferred)
    numbers: dict[int, str] = {1: "one", 2: "two"}
    print({**numbers, 3: "three"})
    empty: dict[str, int] = {}
    print({**empty, **a})
    print({**a, "a": 7}["a"], {**b}["b"])


if __name__ == "__main__":
    main()
