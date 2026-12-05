"""Reads dy_a.NAME through a function that imports dy_a inside itself."""


def label() -> str:
    import dy_a
    return dy_a.NAME + "!"


print("dy_b:", label())
