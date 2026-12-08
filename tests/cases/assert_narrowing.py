"""assert narrows the rest of the block, as SPEC.md 4.3 says."""


def f(x: int | None) -> int:
    assert x is not None
    return x + 1


def g(v: int | str) -> str:
    assert isinstance(v, str)
    return v.upper()


print(f(1), g("hi"))
