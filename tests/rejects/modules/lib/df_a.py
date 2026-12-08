"""y is bound before this def, but a default reading a module variable where the def statement
runs is not supported yet (df_b makes this a cycle)."""
y: int = 1
import lib.df_b  # noqa: E402


def f(n: int = y) -> int:
    return n
