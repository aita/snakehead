# error: 4:11: Value of type "dict_keys[str, int]" is not indexable
def main() -> None:
    d: dict[str, int] = {"a": 1}
    print(d.keys()[0])
