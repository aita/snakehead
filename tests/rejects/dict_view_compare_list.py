# error: 4:11: comparing dict_keys[str, int] and list[str] is not supported
def main() -> None:
    d: dict[str, int] = {"a": 1}
    print(d.keys() == ["a"])
