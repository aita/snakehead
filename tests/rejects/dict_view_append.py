# error: 5:5: "dict_values[str, int]" has no attribute "append"
def main() -> None:
    d: dict[str, int] = {"a": 1}
    vs = d.values()
    vs.append(2)
