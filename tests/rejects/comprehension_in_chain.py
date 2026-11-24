# error: 3:22: a later operand of a comparison chain that needs statements before it (a raising call, a comprehension)
def f(xs: list[int], s: str) -> bool:
    return len(xs) < len([c for c in s]) <= 3
