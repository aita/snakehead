# snakehead: mode=python
"""A bool that dynamic code gives where a union with int is expected, narrowed to int there."""


def after(v: int | str) -> int:
    if isinstance(v, str):
        return 0
    return v + 1


def kind(v: int | float | None) -> str:
    if v is None:
        return "None"
    if isinstance(v, int):
        return f"int {v * 2}"
    return f"float {v}"


def many(vs, n):
    total = 0
    for _ in range(n):
        for v in vs:
            total += after(v)
    return total


for x in [1, True, False]:
    print(after(x), kind(x))
print(after("a"), kind(2.5), kind(None), many([True, 2, "a", False], 3000))
