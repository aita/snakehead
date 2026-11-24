# error: 3:12: `x or []` is not supported yet
def items(xs: list[int] | None) -> list[int]:
    return xs or []   # `and`/`or` give a bool outside a condition: write `xs if xs is not None else []`
