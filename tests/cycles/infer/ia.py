"""double() calls ib.add(); ib.quad() calls double() back."""
import ib


def double(n):
    return ib.add(n, n)
